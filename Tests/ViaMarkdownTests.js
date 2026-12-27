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

function preview(mode, language, text, ros, uiLanguage) {
  doc.body.innerHTML = "<main></main>";
  window.localDocument = {mode, language, text, ros, uiLanguage};
  run("document.js");
  return doc.querySelector("main");
}
const csv = text => preview("sheet","csv",text);
const contents = selector => Array.from(doc.querySelectorAll(selector), n=>n.textContent);
const columns = Array.from({length:512}, (_,i)=>String(i)).join(",");
csv(columns + "\r\n\"\"");
assert.equal(doc.querySelectorAll("td").length,513);
csv("a,b\n".repeat(3000));
assert.equal(doc.querySelectorAll("td").length,6000);
assert.equal(doc.querySelector("[role=note]"),null);
csv("a,b\n".repeat(3001));
assert.ok(doc.querySelector("[role=note]"));
csv("item\n\"\"");
assert.equal(doc.querySelectorAll("tbody tr").length,1);
csv('sep=;\r\nitem;price\r\n"one;1";10\r\n"two\n""2""";-1.2\r\n<script>;0.4\r\n=5+3;');
assert.deepEqual(contents("tbody td:first-child"),["one;1",'two\n"2"',"<script>","=5+3"]);
assert.equal(doc.querySelector("script"),null);
const sort = doc.querySelector("thead td:nth-child(2) button");
for (const values of [["-1.2","0.4","10",""], ["10","0.4","-1.2",""], ["10","-1.2","0.4",""]]) {
  sort.click();
  assert.deepEqual(contents("tbody td:nth-child(2)"),values);
}
const filter = doc.querySelector("input[type=search]");
filter.value = "TWO";
filter.dispatchEvent(new window.Event("input"));
assert.deepEqual(contents("tbody tr:not([hidden]) td:last-child"),["-1.2"]);
assert.match(doc.querySelector("output").textContent,/1.*4/);
doc.querySelector(".sheet-tools button").click();
assert.equal(doc.querySelectorAll("tbody tr:not([hidden])").length,4);
csv("timestamp\n1700000000000000002\n1700000000000000001\n-1");
doc.querySelector("thead button").click();
assert.deepEqual(contents("tbody td"),["-1","1700000000000000001","1700000000000000002"]);
csv("a,b,c,d,e,f,g,h,i,j,k\n".repeat(2800));
assert.equal(doc.querySelectorAll("td").length,30000);
assert.ok(doc.querySelector("[role=note]"));
csv('name;"x,y"\nalpha;1,2');
assert.deepEqual(contents("tbody td"),["alpha","1,2"]);
for (const [type,sep] of [["tsv","\t"],["psv","|"]]) {
  preview("sheet",type,"a"+sep+"b\r1"+sep+"2");
  assert.deepEqual(contents("tbody td"),["1","2"]);
}
console.log("PASS sheet limits, empty fields, dialects, quotes, inert markup, sorting and local filtering");
preview("markdown","md","> [!WARNING]\n> **先备份**\n\n> 常规引用\n\n~~~swift\nlet value = 42\n~~~");
assert.equal(doc.querySelectorAll(".alert").length,1);
assert.equal(doc.querySelector(".alert strong").textContent,"先备份");
assert.equal(doc.querySelector("blockquote:not(.alert)").textContent.trim(),"常规引用");
assert.equal(doc.querySelector("details[open] summary").textContent,"swift");
assert.match(doc.querySelector("pre code").textContent,/let value = 42/);
preview("code","yaml","raw",[[{type:"string", name:"target", value:"<img>", comment:"备注"}],[]]);
assert.equal(doc.querySelectorAll(".ros tr[data-field]").length,1);
assert.match(contents(".ros").join(""),/Request.*target.*<img>.*Response/s);
assert.equal(doc.querySelector("img"),null);
assert.equal(preview("code","yaml","raw").querySelector("pre").textContent,"raw");
console.log("PASS Markdown alerts, collapsible code, ROS interfaces and source fallback");
for (const [locale, filterLabel, warning, header] of [
  [undefined, "Filter rows", "Warning", "Field"],
  ["zh-Hans", "筛选行", "警告", "字段"]
]) {
  preview("sheet", "tsv", "name\tcount\n记录\t2", null, locale);
  assert.equal(doc.querySelector(".sheet-tools input").placeholder, filterLabel);
  assert.deepEqual(contents("tbody td"), ["记录", "2"]);
  preview("markdown", "md", "> [!WARNING]\n> 保留原文", null, locale);
  assert.equal(doc.querySelector(".alert span").textContent, warning);
  assert.equal(doc.querySelector(".alert p").textContent.trim(), "保留原文");
  preview("code", "yaml", "", [[{name:"id",type:"string",value:"",comment:"保留原文"}]], locale);
  assert.equal(doc.querySelector(".ros th").textContent, header);
  assert.equal(doc.querySelector(".ros td:last-child").textContent, "保留原文");
}
console.log("PASS English and Chinese preview controls preserve original text");
window.close();
