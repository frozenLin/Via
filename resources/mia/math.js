(() => {
  "use strict";
  const limit = 8192;
  const pairs = new Map([["$", "$"], ["$$", "$$"], ["\\(", "\\)"], ["\\[", "\\]"]]);

  function opening(src, pos) {
    if (src[pos] === "$") return src[pos+1] === "$" ? "$$" : "$";
    if (src[pos] === "\\" && "([".includes(src[pos+1])) return src.slice(pos,pos+2);
  }

  // Cache misses too. Repeated unmatched openers must not rescan a long paragraph.
  function closing(state, start, end) {
    const src = state.src;
    const next = state.viaMathEnds ??= new Map();
    const cached = next.get(end);
    if (cached && start >= cached.from && start <= cached.to) return cached.to;
    let i = start;
    while ((i = src.indexOf(end,i)) !== -1) {
      let before = i;
      while (before > start && src[before-1] === "\\") before--;
      if ((i-before)%2 === 0) break;
      i++;
    }
    const to = i < 0 ? Infinity : i;
    next.set(end,{from:start,to});
    return to;
  }

  function inline(state, silent) {
    const {src, pos, posMax} = state;
    const open = opening(src,pos);
    if (!open) return false;
    const start = pos+open.length, end = pairs.get(open);
    const wrapped = open === "$" && src[start] === "`";
    const close = wrapped ? "`$" : end;
    const from = wrapped ? start+1 : start;
    const i = closing(state,from,close);
    if (i+close.length > posMax || i-from > 2*limit) return false;
    const tex = src.slice(from,i);
    if (!tex.trim() || tex.includes("`")) return false;
    // Allow balanced padding around $ x $, without joining dollar prices in prose.
    if (open === "$") {
      if (tex.includes("\n") || /^\s/.test(tex) !== /\s$/.test(tex)) return false;
      if (/\d/.test(src[i+close.length]) || /^\s+\d[\d,.]*\s+\p{L}/u.test(tex)) return false;
    }
    if (!silent) {
      const token = state.push("via_math","",0);
      token.content = tex.trim();
      token.markup = src.slice(pos,i+close.length);
      token.block = open === "$$" || open === "\\[";
    }
    state.pos = i+close.length;
    return true;
  }

  function block(state, start, stop, silent) {
    const pos = state.bMarks[start]+state.tShift[start];
    const open = opening(state.src,pos);
    const env = state.src.startsWith("\\begin{",pos)
      && /^\\begin\{((?:equation|align|gather)\*?|aligned|gathered|cases|[bpvV]?matrix)\}/.exec(state.src.slice(pos,pos+32));
    if (!env && open !== "$$" && open !== "\\[") return false;
    const end = env ? "\\end{"+env[1]+"}" : pairs.get(open);
    const begin = pos+(env ? env[0].length : open.length);
    const i = closing(state,begin,end);
    if (i >= state.eMarks[stop-1] || i-pos > 2*limit) return false;
    let line = start;
    while (state.eMarks[line] < i) {
      line++;
      const left = state.bMarks[line]+state.tShift[line];
      if (left < state.eMarks[line] && state.sCount[line] < state.blkIndent) return false;
      if (/^(`{3}|~{3})/.test(state.src.slice(left,left+3))) return false;
    }
    if (state.src.slice(i+end.length,state.eMarks[line]).trim()) return false;
    const raw = state.getLines(start,line+1,state.blkIndent,false).trim();
    const tex = env ? raw : raw.slice(open.length,-end.length).trim();
    if (!tex || tex.includes("`")) return false;
    if (!silent) {
      const token = state.push("via_math","",0);
      token.content = tex;
      token.markup = raw;
      token.map = [start,line+1];
      state.line = line+1;
    }
    return true;
  }

  // KaTeX emits the expression in three representations. Use TeX just once in the outline.
  window.viaMathHeading = heading => {
    if (!heading.querySelector(".katex")) return heading.textContent;
    const copy = heading.cloneNode(true);
    copy.querySelectorAll(".katex").forEach(node => node.replaceWith(node.querySelector("annotation")?.textContent ?? node.textContent));
    return copy.textContent;
  };

  window.viaMath = md => {
    let remaining = 65536, output = 8*1024*1024;
    function render(tex, displayMode) {
      if (!tex || tex.length > limit || tex.length+64 > remaining || output <= 0) return;
      remaining -= tex.length+64;
      try {
        const html = window.katex.renderToString(tex, {
          displayMode, trust:false, throwOnError:true, strict:"ignore", maxSize:20, maxExpand:500
        });
        output -= html.length;
        if (output >= 0) return html;
      } catch { /* Keep unsupported input readable. */ }
    }
    md.inline.ruler.before("escape","via_math",inline);
    md.block.ruler.before("fence","via_math",block,{alt:["paragraph","reference","blockquote","list"]});
    md.renderer.rules.via_math = (tokens,i) => {
      const token = tokens[i];
      const html = render(token.content,token.block);
      if (html) return html;
      const raw = "<code>"+md.utils.escapeHtml(token.markup)+"</code>";
      return token.map ? "<pre>"+raw+"</pre>" : raw;
    };
    const fence = md.renderer.rules.fence;
    md.renderer.rules.fence = (tokens,i,...args) => {
      const token = tokens[i];
      if (/^(math|tex|latex)$/i.test(token.info.trim())) {
        let tex = token.content.trim();
        const open = opening(tex,0);
        if (open && tex.endsWith(pairs.get(open))) tex = tex.slice(open.length,-open.length).trim();
        const html = render(tex,true);
        if (html) return html;
      }
      return fence(tokens,i,...args);
    };
  };
})();
