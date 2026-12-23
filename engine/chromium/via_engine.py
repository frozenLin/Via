"""Build and check Via's source engine. Receipts are local consistency checks, not signatures."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys

REPO = Path(__file__).resolve().parents[2]
TAG = "159.0.8154.113"
REVISION = "d5259508ce2741a8a95a777bc5322901f84ffbf2"
PRODUCTS = {"local": ("Via", "Via Safe Storage"), "test": ("ViaTest", "VQA Safe Storage")}
KEYCHAIN = Path("components/os_crypt/common/keychain_password_mac.mm")
FRAMEWORK = Path("Cra.app/Contents/Frameworks/Cra Framework.framework")
RECEIPT = "via-engine.json"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def marker(product):
    return f"via-source:{product}:{REVISION}"


def brand_keychain(work, mode):
    """Runs in the patcher's temporary source tree, before a file reaches the checkout."""
    product, service = PRODUCTS[mode]
    path = work / KEYCHAIN
    old = 'const char kDefaultServiceName[] = "Cra Safe Storage";'
    source = path.read_text()
    require(source.count(old) == 1, "unexpected upstream Keychain source")
    # The Mach-O linker retains this constant even with dead stripping enabled. A renamed
    # prebuilt framework has no source marker. Keep the existing Chromium account and ABI.
    new = (f'const char kDefaultServiceName[] = "{service}";\n'
           f'[[gnu::used]] static const char kViaSource[] = "{marker(product)}";')
    path.write_text(source.replace(old, new))


def digest(paths, root):
    """Include relative names, symlink targets and file data. Never follow links outside the package."""
    result = hashlib.sha256()
    for path in sorted(paths):
        if path.is_symlink():
            link = os.readlink(path)
            require(not Path(link).is_absolute() and root in path.resolve(strict=True).parents,
                    "unexpected framework symlink")
            payload = "link:" + link
        elif path.is_file():
            content = hashlib.sha256()
            with path.open("rb") as file:
                for block in iter(lambda: file.read(1024 * 1024), b""):
                    content.update(block)
            payload = f"{path.stat().st_mode & 0o111}:{content.hexdigest()}"
        elif path.is_dir():
            continue
        else:
            raise ValueError("missing or special file in engine inputs")
        result.update(f"{path.relative_to(root)}\0{payload}\0".encode())
    return result.hexdigest()


def inputs():
    paths = [p for p in (REPO / "engine/chromium").rglob("*") if "__pycache__" not in p.parts]
    paths.extend(REPO / p for p in ("Sources/CraEngine/include/CraEngine.h", "Sources/CraEngine/CraContentBlocker.h",
                                    "Sources/CraEngine/CraSafeBrowsingUpdate.h", "resources/AppIcon.icns",
                                    "scripts/build-chromium.sh"))
    return digest(paths, REPO)


def write(path, data):
    # Publish only complete receipts. An interrupted build must not leave a previous success.
    temporary = path.with_name(f".{path.name}.{os.getpid()}")
    with temporary.open("x") as file:
        json.dump(data, file, sort_keys=True)
        file.write("\n")
    temporary.replace(path)


def matches(path, data):
    return not path.is_symlink() and path.is_file() and json.loads(path.read_text()) == data


class Engine:
    def __init__(self, root, mode):
        require(mode in PRODUCTS, "set VIA_BUILD to local or test")
        require(root.is_absolute() and not any(c.isspace() for c in str(root)),
                "CHROMIUM_ROOT must be a dedicated absolute path without whitespace")
        root = root.resolve()
        require(root != REPO and REPO not in root.parents and root not in REPO.parents,
                "use a separate Chromium checkout outside the app repository")
        self.product, self.service = PRODUCTS[mode]
        self.src = root / "src"
        self.out = self.src / "out" / (self.product + "_arm64")
        for target in (self.src / "cra", self.out / "args.gn", root / ".gclient", root / ".cra-tag"):
            require(target.resolve() == target, "linked Chromium tree, output, or configuration")
        self.record = self.out / RECEIPT
        self.overlay = root / ".via-overlay.json"

    def checkout(self):
        def git(*args):
            return subprocess.check_output(["git", "-C", self.src, *args], text=True).strip()
        require(git("config", "--get", "remote.origin.url").removesuffix(".git") in
                ("https://chromium.googlesource.com/chromium/src", "https://github.com/chromium/chromium"),
                "expected the official Chromium repository")
        require(git("rev-parse", "HEAD") == REVISION == git("rev-parse", f"refs/tags/{TAG}^{{commit}}"),
                "expected the pinned Chromium tag and revision")
        version = dict(row.split("=", 1) for row in (self.src / "chrome/VERSION").read_text().splitlines() if "=" in row)
        require(".".join(version[k] for k in ("MAJOR", "MINOR", "BUILD", "PATCH")) == TAG, "wrong Chromium version")

    def identity(self):
        return dict(mode="source", product=self.product, keychain=self.service, arch="arm64",
                    tag=TAG, revision=REVISION, inputs=inputs())

    def applied(self, save=False):
        self.checkout()
        path = self.src / KEYCHAIN
        source = path.read_text()
        require(path.resolve() == path and f'kDefaultServiceName[] = "{self.service}";' in source
                and marker(self.product) in source, "run apply for this product first")
        state = dict(self.identity(), applied=digest([path, *(self.src / "cra").rglob("*")], self.src))
        if save:
            write(self.overlay, state)
        require(matches(self.overlay, state), "engine inputs changed, repeat apply and gen")
        return state

    def build_state(self):
        args = self.out / "args.gn"
        require(args.resolve() == args, "linked GN configuration")
        return dict(self.identity(), gn=hashlib.sha256(args.read_bytes()).hexdigest())

    def receipt(self, framework):
        require(framework.resolve() == framework, "linked framework root")
        binary = framework / "Versions" / TAG / "Cra Framework"
        require(binary.resolve() == binary and (framework / "Cra Framework").resolve(strict=True) == binary,
                "unexpected Chromium framework version or layout")
        tree = digest(framework.rglob("*"), framework)
        data = binary.read_bytes()
        require(data.count(self.service.encode() + b"\0") == 1 and marker(self.product).encode() + b"\0" in data,
                "missing source marker or wrong service in framework")
        info = plistlib.loads((binary.parent / "Resources/Info.plist").read_bytes())
        require(info.get("CFBundleShortVersionString") == TAG and info.get("CFBundleExecutable") == binary.name,
                "unexpected framework metadata")
        for suffix in ("", " (Renderer)", " (GPU)"):
            name = "Cra Helper" + suffix
            helper = binary.parent / "Helpers" / f"{name}.app/Contents/MacOS" / name
            require(helper.is_file() and os.access(helper, os.X_OK), "missing Chromium helper")
        arch = subprocess.check_output(["xcrun", "lipo", "-archs", binary], text=True).strip()
        exports = subprocess.check_output(["xcrun", "nm", "-gU", binary]).split()
        require(arch == "arm64" and {b"_CraEngineMain", b"_OBJC_CLASS_$_CraBrowser"}.issubset(exports),
                "wrong architecture or missing bridge")
        return dict(self.build_state(), framework=tree)

    def compile(self):
        self.applied()
        before = self.build_state()
        require(matches(self.out / ".via-gn.json", before), "run gen for this product first")
        # Siso only honours autoninja's -j for local jobs when the count fits the host.
        cpus = os.cpu_count() or 1
        jobs = int(os.environ.get("VIA_JOBS", min(10, cpus)))
        require(1 <= jobs <= cpus, f"VIA_JOBS must be between 1 and {cpus}")
        self.record.unlink(missing_ok=True)
        # Each Blink generator creates a process per CPU, independent of Ninja's -j.
        # Finish them serially before allowing the full C++ compile to fan out.
        for target, limit in (("generate_bindings_all", 1), ("chrome", jobs)):
            subprocess.run(["nice", "-n", "15", "autoninja", "-C", self.out.relative_to(self.src),
                            "-j", str(limit), target], cwd=self.src, check=True)
        self.applied()
        require(before == self.build_state(), "build inputs changed during compilation")
        write(self.record, self.receipt(self.out / FRAMEWORK))

    def verify(self, copy=None):
        self.checkout()
        require(self.record.is_file(), "no local receipt, build the source engine first")
        require(matches(self.record, self.receipt(copy or self.out / FRAMEWORK)), "stale or changed source engine")


def main(command, *args):
    engine = Engine(Path(os.environ["CHROMIUM_ROOT"]), os.environ["VIA_BUILD"])
    if command == "out":
        require(args == (TAG, "arm64"), "unreviewed Chromium tag or target architecture")
        print(engine.out.relative_to(engine.src))
    elif command == "checkout":
        engine.checkout()
    elif command == "applied":
        engine.applied(save=True)
    elif command == "ready":
        engine.applied()
    elif command == "generated":
        engine.applied()
        write(engine.out / ".via-gn.json", engine.build_state())
    elif command == "build":
        engine.compile()
    elif command == "locate":
        engine.verify()
        print(engine.out)
    elif command == "copy":
        engine.verify(Path(args[0]))
    else:
        raise ValueError("unknown source engine command")


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except (OSError, ValueError, RuntimeError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(f"Via source engine: {error}")
