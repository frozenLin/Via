#!/usr/bin/env python3
"""Exercise the packaged Markdown preview in ViaTest's actual WKWebView."""
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, workspace

SAMPLE = r"""
# AI 笔记 $x_1$
速度 $v = \frac{d}{t}$，能量 \(E=mc^2\)。

$$
\begin{aligned}
a &= b + c \\
y &= \sum_{i=1}^n x_i
\end{aligned}
$$

\[ \int_0^1 x^2 dx \]

```latex
\sqrt{a^2 + b^2}
```

```mermaid
flowchart LR
    A[输入] --> B{判断}
    B -->|是| C[输出]
```

~~~Mermaid
sequenceDiagram
    Alice->>Bob: Hello
    Bob-->>Alice: OK
~~~

```mermaid
this is not a diagram
```

```mermeid
classDiagram
    Animal <|-- Duck
```

```mermaid
%%{init: {"securityLevel":"loose"}}%%
graph TD
 A --> B
```

```python
value = "$x_i$"
```

<script>window.miaInjected=true</script>
[external](https://example.invalid/)
"""

def verify(app, file, expected):
    app.debug("mia preview markdown", miaOpen=str(file))
    end = time.monotonic() + 25
    values = {}
    while time.monotonic() < end:
        time.sleep(.25)
        line = app.debug("mia verification ", miaCheck=1)
        values = dict(re.findall(r"(\w+)=(\w+)", line))
        if values.get("ready") == "1" and values.get("mathFont") == "true":
            break
    for key, value in dict(ready=1, mathFont="true", injected="false", graphLinks=0, **expected).items():
        if values.get(key) != str(value):
            raise AssertionError((key, value, values))
    print("PASS packaged Markdown", expected)


if __name__ == "__main__":
    with workspace() as root, Browser(root) as browser:
        for i, (text, expected) in enumerate([
            (SAMPLE, dict(math=6, display=3, diagrams=3, images=3, outline=1, folds=3)),
            (r"单独的行内公式 $x_2$ 和代码 `$x$`", dict(math=1, display=0, diagrams=0)),
            (SAMPLE, dict(math=6, display=3, diagrams=3, images=3, outline=1, folds=3)),
        ]):
            if i == 1:
                # A fresh preview must be readable in the space's actual default container.
                browser.debug(tabContainersEnabled=1)
                containers = browser.debug("containers preview: ", containers="preview")
                name = containers.split("containers preview: ")[1].split(",")[0]
                assert name and browser.debug("space container ", spaceContainer=name).endswith(": " + name)
            file = root / f"preview-{i}.md"
            file.write_text(text)
            verify(browser, file, expected)
