// Parse one diagram at a time outside the page. Only an inert image is exposed
// to the document; no inline SVG, callbacks or page-provided configuration.
window.viaDiagrams = async (root, zh) => {
  const blocks = Array.from(root.querySelectorAll("pre > code")).filter(code =>
    /^language-(mermaid|mermeid)$/i.test(code.className));
  if (!blocks.length) return;

  function render() {
    const engine = self.mermaid;
    self.onmessage = async ({data}) => {
      try {
        engine.initialize({startOnLoad:false, securityLevel:"strict", htmlLabels:false,
          theme:data.dark ? "dark" : "default", maxTextSize:32768, maxEdges:500});
        const {svg, width, height} = await engine.render("viaDiagram",data.source);
        if (svg.length > 2*1024*1024 || !(width > 0 && height > 0) ||
            Math.max(width,height) > 20000 || width*height > 16000000) throw Error();
        self.postMessage({svg, width});
      } catch { self.postMessage(null); }
    };
  }

  const dark = matchMedia("(prefers-color-scheme: dark)").matches;
  const url = URL.createObjectURL(new Blob(["self.window=self;\n(",window.viaDiagramWorker,
    ")();\n(",render,")();"],{type:"text/javascript"}));
  let worker, remaining = 131072;
  function draw(source) {
    worker ??= new Worker(url);
    return new Promise((resolve,reject) => {
      const timer = setTimeout(reject,4000);
      worker.onerror = () => { clearTimeout(timer); reject(); };
      worker.onmessage = event => { clearTimeout(timer); resolve(event.data); };
      worker.postMessage({source,dark});
    });
  }
  try {
    for (const [index,code] of blocks.entries()) {
      const source = code.textContent.trim(), details = code.closest("details");
      const label = details.querySelector("summary");
      label.textContent = zh ? "Mermaid · 正在绘制" : "Mermaid · Rendering…";
      try {
        if (index >= 32 || !source || source.length > Math.min(32768,remaining) ||
            /%%\s*\{|^---\s*$/m.test(source)) throw Error();
        remaining -= source.length;
        const result = await draw(source);
        if (!result) throw Error();
        const image = new Image();
        image.className = "via-diagram";
        image.alt = zh ? "Mermaid 图表" : "Mermaid diagram";
        image.width = Math.ceil(result.width);
        const blob = URL.createObjectURL(new Blob([result.svg],{type:"image/svg+xml"}));
        try {
          image.src = blob;
          await image.decode();
          if (!image.naturalWidth) throw Error();
          label.textContent = zh ? "Mermaid · 查看源码" : "Mermaid · View source";
          details.open = false;
          details.before(image);
        } finally { URL.revokeObjectURL(blob); }
      } catch {
        worker?.terminate();
        worker = null;
        label.textContent = zh ? "Mermaid · 无法绘制，保留源码" : "Mermaid · Couldn’t render diagram. Showing source.";
        details.open = true;
      }
    }
  } finally {
    worker?.terminate();
    URL.revokeObjectURL(url);
  }
};
