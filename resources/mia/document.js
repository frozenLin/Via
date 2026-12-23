(() => {
  "use strict";
  const { text, mode, language } = window.localDocument;
  const root = document.querySelector("main");
  const escape = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  function highlight(code, lang) {
    if (code.length < 160000 && /^[\w+-]+$/.test(lang) && hljs.getLanguage(lang)) {
      try { return hljs.highlight(code, {language:lang, ignoreIllegals:true}).value; } catch {}
    }
    return escape(code);
  }
  function sheet() {
    const separator = language === "tsv" ? "\t" : ",";
    const table = document.createElement("table");
    const headers = table.createTHead();
    const body = table.createTBody();
    let row = headers.insertRow();
    let field = "", quoted = false, cells = 0;
    for (let i = 0; i <= text.length; i++) {
      let c = text[i];
      if (c === '"') {
        if (quoted && text[i + 1] === '"') { field += '"'; i++; }
        else if (quoted || !field.length) quoted = !quoted;
        else field += c;
      } else if (c === undefined || (!quoted && (c === separator || c === "\n" || c === "\r"))) {
        if (c === undefined && !field && !row.cells.length) { row.remove(); break; }
        row.insertCell().textContent = field;
        field = "";
        if (++cells >= 30000 || row.cells.length >= 512 || table.rows.length >= 3000) {
          root.append("预览限制为 3,000 行、512 列或 30,000 个单元格。"); break;
        }
        if (c === "\r" && text[i+1] === "\n") i++;
        if (c !== separator && c !== undefined) row = body.insertRow();
      } else field += c;
    }
    root.append(table);
    root.dataset.rows = table.rows.length;
  }
  if (mode === "markdown") {
    const md = markdownit({ html:false, highlight, linkify:false });
    md.renderer.rules.image = (tokens,i) => {
      const t = tokens[i], path = t.attrGet("src") || "";
      const alt = md.utils.escapeHtml(t.content || "图片");
      if (/^([a-z][a-z0-9+.-]*:|\/|\\)/i.test(path)) return "[" + alt + "]";
      return '<img loading="lazy" alt="'+alt+'" src="mia-image://local/'+md.utils.escapeHtml(path)+'">';
    };
    root.innerHTML = md.render(text);
    root.querySelectorAll("li").forEach(li => {
      const n = (li.firstElementChild?.tagName === "P" ? li.firstElementChild : li).firstChild;
      if (!n || n.nodeType !== 3 || !/^\[[xX ]\] /.test(n.nodeValue)) return;
      const box = document.createElement("input");
      box.type = "checkbox"; box.disabled = true; box.checked = n.nodeValue[1] !== " ";
      n.nodeValue = n.nodeValue.slice(4); n.before(box);
    });
    const occurrences = new Map();
    root.querySelectorAll("h1,h2,h3,h4,h5,h6").forEach(h => {
      const base = h.textContent.trim().toLowerCase().replace(/[^\p{L}\p{M}\p{N}\s_-]/gu,"").replace(/\s+/g,"-") || "section";
      let suffix = occurrences.get(base) || 0;
      while (document.getElementById(suffix ? base+"-"+suffix : base)) suffix++;
      h.id = suffix ? base+"-"+suffix : base;
      occurrences.set(base,suffix+1);
    });
    root.querySelectorAll("a[href]").forEach(link => {
      const href = link.getAttribute("href");
      link.removeAttribute("href");
      if (href.startsWith("#")) {
        let id;
        try { id = decodeURIComponent(href.slice(1)); } catch { return; }
        const target = document.getElementById(id) || document.getElementById(id.toLowerCase());
        if (target) {
          link.href = href;
          link.addEventListener("click", e=>{e.preventDefault();target.scrollIntoView();});
        }
      } else if (href && !/^([a-z][a-z0-9+.-]*:|\/|\\)/i.test(href)) {
        let path;
        try { path = decodeURIComponent(href.split(/[?#]/,1)[0]); } catch { return; }
        if (!path || /(^\/|[\\:]|(^|\/)\.\.(\/|$))/.test(path)) return;
        link.dataset.document = "";
        link.href = "via-document://local/?path="+encodeURIComponent(path);
      } else link.title = "本地预览已停用外部链接";
    });
  } else if (mode === "sheet") sheet();
  else {
    const pre = document.createElement("pre");
    pre.innerHTML = mode === "code" ? highlight(text,language) : escape(text);
    root.append(pre);
  }
  root.className = mode;
  document.body.dataset.ready = "1";
})();
