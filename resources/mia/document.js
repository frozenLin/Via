(() => {
  "use strict";
  const { text, mode, language, ros, uiLanguage = "en" } = window.localDocument;
  const zh = uiLanguage.startsWith("zh");
  document.documentElement.lang = uiLanguage;
  const root = document.querySelector("main");
  const escape = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  function highlight(code, lang) {
    if (code.length < 160000 && /^[\w+-]+$/.test(lang) && hljs.getLanguage(lang)) {
      try { return hljs.highlight(code, {language:lang, ignoreIllegals:true}).value; } catch {}
    }
    return escape(code);
  }
  function element(tag, label = "") {
    const node = document.createElement(tag);
    node.textContent = label;
    return node;
  }
  function delimiter() {
    if (language === "tsv") return ["\t",0];
    if (language === "psv") return ["|",0];
    const explicit = /^sep=([,;|\t])(?:\r\n?|\n)/i.exec(text);
    if (explicit) return [explicit[1],explicit[0].length];
    const counts = new Map([[",",0],[";",0],["\t",0],["|",0]]);
    let quoted = false;
    for (const ch of text) {
      if (ch === '"') quoted = !quoted;
      if (quoted) continue;
      if (ch === "\n" || ch === "\r") break;
      if (counts.has(ch)) counts.set(ch, counts.get(ch)+1);
    }
    return [Array.from(counts).sort((a,b)=>b[1]-a[1])[0][0],0];
  }
  function readSheet() {
    const [separator,start] = delimiter();
    const rows = [];
    let row = [], field = "", quoted = false, cells = 0, limited = false;
    for (let i = start; i < text.length; i++) {
      if (rows.length === 3000 || cells === 30000) { limited = true; break; }
      const c = text[i];
      if (c === '"') {
        if (quoted && text[i + 1] === '"') { field += '"'; i++; }
        else if (quoted || !field.length) quoted = !quoted;
        else field += c;
      } else if (!quoted && (c === separator || c === "\n" || c === "\r")) {
        finishCell();
        if (c === separator) {
          if (i === text.length-1) finishCell();
          continue;
        }
        if (c === "\r" && text[i+1] === "\n") i++;
        rows.push(row);
        row = [];
        continue;
      } else field += c;
      if (i === text.length-1) finishCell();
    }
    function finishCell() {
      if (row.length < 512 && cells < 30000) { row.push(field); cells++; }
      else limited = true;
      field = "";
    }
    if (row.length) rows.push(row);
    return {rows, limited};
  }
  function sheet() {
    const {rows,limited} = readSheet();
    root.dataset.rows = rows.length;
    if (!rows.length) { root.append(zh ? "没有数据" : "No data"); return; }
    const bar = element("div"), filter = element("input"), count = element("output"), reset = element("button",zh ? "还原" : "Reset");
    bar.className = "sheet-tools";
    filter.type = "search";
    filter.placeholder = zh ? "筛选行" : "Filter rows";
    filter.setAttribute("aria-label",filter.placeholder);
    filter.autocomplete = "off";
    filter.spellcheck = false;
    bar.append(filter,count,reset);
    root.append(bar);
    if (limited) {
      const note = element("div",zh ? "预览限制为 3,000 行、512 列或 30,000 个单元格。"
        : "Preview limited to 3,000 rows, 512 columns or 30,000 cells.");
      note.setAttribute("role","note");
      root.append(note);
    }
    const table = element("table"), header = table.createTHead().insertRow(), body = table.createTBody();
    const data = rows.slice(1).map(values=>{
      const row = body.insertRow();
      for (const value of values) row.insertCell().textContent = value;
      return {row, values, search:values.join("\t").toLowerCase()};
    });
    let column = -1, direction = 0;
    const collator = new Intl.Collator(uiLanguage,{numeric:true,sensitivity:"base"});
    rows[0].forEach((name,index)=>{
      const cell = header.insertCell(), button = element("button",name || (zh ? "列 " : "Column ")+(index+1));
      cell.setAttribute("role","columnheader");
      button.title = zh ? "点击切换升序、降序与原始顺序" : "Switch between ascending, descending and original order";
      button.onclick = () => {
        const next = index !== column ? 1 : direction === 1 ? -1 : 0;
        sort(index,next);
      };
      cell.append(button);
    });
    function sort(index,next) {
      if (direction) header.cells[column].removeAttribute("aria-sort");
      column = index;
      direction = next;
      const ordered = data.slice();
      if (direction) {
        header.cells[column].setAttribute("aria-sort",direction > 0 ? "ascending":"descending");
        // Preserve nanosecond timestamps that exceed JavaScript's safe integer range.
        for (const item of ordered) {
          item.key = (item.values[column] || "").trim();
          item.number = /^[+-]?\d{1,128}$/.test(item.key) ? BigInt(item.key) : Number(item.key);
        }
        const numeric = ordered.every(item=>typeof item.number === "bigint" || Number.isFinite(item.number));
        ordered.sort((a,b)=>{
          if (!a.key || !b.key) return Number(!a.key)-Number(!b.key);
          if (!numeric) return direction * collator.compare(a.key,b.key);
          return direction * (a.number < b.number ? -1 : a.number > b.number ? 1 : 0);
        });
      }
      body.replaceChildren(...ordered.map(item=>item.row));
      update();
    }
    function update() {
      const query = filter.value.trim().toLowerCase();
      let visible = 0;
      for (const item of data) {
        item.row.hidden = !item.search.includes(query);
        if (!item.row.hidden) visible++;
      }
      count.textContent = visible + " / " + data.length + (zh ? " 行" : data.length === 1 ? " row" : " rows");
      reset.disabled = !direction && !filter.value;
    }
    filter.oninput = update;
    reset.onclick = () => { filter.value = ""; sort(-1,0); };
    update();
    const scroll = element("div");
    scroll.className = "sheet-scroll";
    scroll.append(table);
    root.append(scroll);
  }
  function rosInterface() {
    const titles = (zh ? [null,["消息"],["请求","响应"],["目标","结果","反馈"]]
      : [null,["Message"],["Request","Response"],["Goal","Result","Feedback"]])[ros.length];
    const columns = zh ? ["字段","类型","默认值或常量","说明"] : ["Field","Type","Default or constant","Description"];
    ros.forEach((fields,index)=>{
      const section = element("section");
      section.className = "ros";
      section.append(element("h3",titles[index]+" · "+fields.length));
      root.append(section);
      if (!fields.length) { section.append(zh ? "无字段" : "No fields"); return; }
      const table = element("table"), head = table.createTHead().insertRow();
      for (const title of columns) head.append(element("th",title));
      const body = table.createTBody();
      for (const field of fields) {
        const row = body.insertRow();
        row.dataset.field = "";
        for (const key of ["name","type","value","comment"]) row.insertCell().textContent = field[key];
      }
      section.append(table);
    });
  }
  if (mode === "markdown") {
    const md = markdownit({ html:false, highlight, linkify:false });
    window.viaMath?.(md);
    md.renderer.rules.image = (tokens,i) => {
      const t = tokens[i], path = t.attrGet("src") || "";
      const alt = md.utils.escapeHtml(t.content || (zh ? "图片" : "Image"));
      if (/^([a-z][a-z0-9+.-]*:|\/|\\)/i.test(path)) return "[" + alt + "]";
      return '<img loading="lazy" alt="'+alt+'" src="mia-image://local/'+md.utils.escapeHtml(path)+'">';
    };
    root.innerHTML = md.render(text);
    root.querySelectorAll("blockquote > p:first-child").forEach(p=>{
      const node = p.firstChild;
      if (node?.nodeType !== 3) return;
      const marker = /^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\](?:\n|$)/i.exec(node.nodeValue);
      if (!marker) return;
      const box = p.parentElement, type = marker[1].toLowerCase();
      box.className = "alert";
      box.dataset.type = type;
      const labels = zh ? {note:"备注",tip:"提示",important:"重要",warning:"警告",caution:"注意"}
        : {note:"Note",tip:"Tip",important:"Important",warning:"Warning",caution:"Caution"};
      box.prepend(element("span",labels[type]));
      node.nodeValue = node.nodeValue.slice(marker[0].length);
      if (!p.textContent && !p.children.length) p.remove();
    });
    root.querySelectorAll("pre > code").forEach(code=>{
      const block = element("details"), pre = code.parentElement;
      block.open = true;
      pre.before(block);
      block.append(element("summary",code.className.replace(/^language-/,"") || (zh ? "代码" : "Code")),pre);
    });
    root.querySelectorAll("li").forEach(li => {
      const n = (li.firstElementChild?.tagName === "P" ? li.firstElementChild : li).firstChild;
      if (!n || n.nodeType !== 3 || !/^\[[xX ]\] /.test(n.nodeValue)) return;
      const box = document.createElement("input");
      box.type = "checkbox"; box.disabled = true; box.checked = n.nodeValue[1] !== " ";
      n.nodeValue = n.nodeValue.slice(4); n.before(box);
    });
    const occurrences = new Map();
    root.querySelectorAll("h1,h2,h3,h4,h5,h6").forEach(h => {
      const title = h.dataset.outline = window.viaMathHeading?.(h) ?? h.textContent;
      const base = title.trim().toLowerCase().replace(/[^\p{L}\p{M}\p{N}\s_-]/gu,"").replace(/\s+/g,"-") || "section";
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
      } else link.title = zh ? "本地预览已停用外部链接" : "External links are disabled in local previews";
    });
  } else if (mode === "sheet") sheet();
  else if (ros) rosInterface();
  else {
    const pre = document.createElement("pre");
    pre.innerHTML = mode === "code" ? highlight(text,language) : escape(text);
    root.append(pre);
  }
  root.className = mode;
  const ready = () => { document.body.dataset.ready = "1"; };
  if (mode === "markdown" && window.viaDiagrams) window.viaDiagrams(root,zh).then(ready,ready);
  else ready();
})();
