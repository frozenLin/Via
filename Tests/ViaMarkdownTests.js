"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");
const assets = path.join(__dirname, "../resources/mia");
const { window } = new JSDOM("<body><main></main></body>", {runScripts:"outside-only"});
const doc = window.document;
const run = file => window.eval(fs.readFileSync(path.join(assets,file),"utf8"));
run("markdown-it.min.js");
run("highlight.min.js");
window.localDocument = {
  mode:"markdown", language:"md",
  text:"# 巡检记录\n\n## 同名\n\n## 同名\n\n### 传感器\n\n" +
    "[目录](#传感器) [文件](models/小车.ply) [外链](https://example.invalid) [越界](../sample.pdf) [隐藏](%2e%2e/sample.pdf)\n\n" +
    "[协议](via-document://local/?path=foo) [绝对](/etc/hosts) [编码](%2Fprivate/data)\n\n" +
    "<script>window.miaInjected=true</script>\n- [x] 仿真\n- [ ] 实机",
};
run("document.js");
assert.equal(doc.body.dataset.ready,"1");
assert.deepEqual(Array.from(doc.querySelectorAll("main :is(h1,h2,h3)"),h=>h.id),["巡检记录","同名","同名-1","传感器"]);
let destination;
window.HTMLElement.prototype.scrollIntoView = function () { destination = this.id; };
doc.querySelector("a").click();
assert.equal(destination,"传感器");
assert.equal(doc.querySelectorAll("a[href]").length,2);
assert.equal(doc.querySelectorAll("a[data-document]").length,1);
const url = new URL(doc.querySelector("a[data-document]").href);
assert.equal(url.protocol,"via-document:");
assert.equal(url.searchParams.get("path"),"models/小车.ply");
assert.equal(doc.querySelectorAll("input[disabled]").length,2);
assert.equal(doc.querySelectorAll("script").length,0);
assert.equal(window.miaInjected, undefined);
console.log("PASS Markdown duplicate headings, Chinese anchor, local link encoding, blocked outbound links, HTML and tasks");
window.close();
