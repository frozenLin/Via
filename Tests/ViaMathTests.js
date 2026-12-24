"use strict";
const assert = require("node:assert/strict");
const { JSDOM } = require("jsdom");
const { window } = new JSDOM("<main></main>");
global.window = window;
window.katex = require("katex");
const markdownit = require("../resources/mia/markdown-it.min.js");
require("../resources/mia/math.js");
const doc = window.document;
const all = selector => [...doc.querySelectorAll(selector)];
const formulas = () => all(".katex annotation").map(node => node.textContent);
function preview(text) {
  const md = markdownit({html:false});
  window.viaMath(md);
  doc.querySelector("main").innerHTML = md.render(text);
}

preview(String.raw`# 计算 $x_1$ 与 **速度**
中文$E=mc^2$，\( x_i * y_j \)，$\text{费率} = 5\%$。

| 列 | 值 |
|---|---|
| 估计 | $\hat{x}_t$ |
- 结果 $x_1^2$
- **结论** \(a_b+c_d\)
`);
assert.deepEqual(formulas(), ["x_1","E=mc^2","x_i * y_j","\\text{费率} = 5\\%","\\hat{x}_t","x_1^2","a_b+c_d"]);
assert.equal(window.viaMathHeading(doc.querySelector("h1")), "计算 x_1 与 速度");
assert.equal(all("td .katex").length,1);
assert.equal(all("li .katex").length,2);
assert.equal(all(".katex-display").length,0);
console.log("PASS inline math in headings, tables, lists and CJK alongside emphasis");

preview(String.raw`推导
$$
\begin{aligned}
a &= b + c \\
  &= d
\end{aligned}
$$
\[
\frac{\partial x}{\partial t}
\]
> $$ a^2 + b^2 = c^2 $$
- 旋转
  \[
    \begin{bmatrix} 0 & 1 \\ -1 & 0 \end{bmatrix}
  \]

\begin{align*}
x &= y \\
y &= z
\end{align*}

再看 $$x+y$$ 和 \[z\]。`);
assert.equal(all(".katex-display").length,7);
assert.equal(all("blockquote .katex-display").length,1);
assert.equal(all("li .katex-display").length,1);
assert.match(formulas()[0],/\\begin\{aligned\}.*\\\\.*\\end\{aligned\}/s);
assert.ok(formulas().includes("\\frac{\\partial x}{\\partial t}"));
console.log("PASS display, multiline, alignment, quoted and nested math");

preview("~~~math\n\\sum_{i=0}^n i\n~~~\n\n```LaTeX\n$$x^2$$\n```\n\n~~~tex\nx\n~~~\n\n" +
  "`$a$` and `\\(b\\)` and $\u0060c\u0060$\n\n~~~js\nconst value = '$demo$';\n~~~\n\n    $foo$");
assert.deepEqual(formulas(), ["\\sum_{i=0}^n i","x^2","x","c"]);
assert.equal(all("code .katex").length,0);
assert.deepEqual(all("code").map(n=>n.textContent.trim()), ["$a$","\\(b\\)","const value = '$demo$';","$foo$"]);
preview(String.raw`价格 $5.00 到 $10.00，\$20，\$x\$；公式 $x+1$ 和 $\text{cost}=\$2$。`);
assert.deepEqual(formulas(),["x+1","\\text{cost}=\\$2"]);
assert.match(doc.body.textContent,/价格 \$5.00 到 \$10.00，\$20，\$x\$/);
preview("Cost $ 5 and $ 7. Then $ x + y $ and $ab$$cd$.");
assert.deepEqual(formulas(),["x + y","ab","cd"]);
preview("$$\n~~~js\nconst s = '$code$'\n~~~\n$$");
assert.deepEqual(formulas(),[]);
assert.equal(all("pre code.language-js").length,1);
console.log("PASS math fences, protected code spans and blocks, escapes and currency");

preview(String.raw`$\Unknown{<img src=x>}$ $x$ $\href{https://example.invalid}{x}$ $\htmlStyle{color:red}{abc}$

$$
\badInput{<script>alert(0)</script>}
$$

~~~tex
\missing{
~~~
`);
assert.equal(all("a,img,script,[style*='color:red']").length,0);
assert.match(doc.body.textContent,/\$\\Unknown\{<img src=x>\}\$/);
assert.match(doc.body.textContent,/\\badInput\{<script>/);
assert.match(doc.body.textContent,/\\missing/);
assert.ok(formulas().includes("x"));
preview("$$" + "x".repeat(10000) + "$$\n\n$a$");
assert.deepEqual(formulas(),["a"]);
assert.ok(doc.body.textContent.includes("x".repeat(10000)));
console.log("PASS local inert fallback for invalid markup and oversized formulas");
window.close();
