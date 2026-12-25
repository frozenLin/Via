// popup.html?slow=<origin>: still loading until the fixture server answers, 4 s later.
const slow = new URLSearchParams(location.search).get('slow');
const port = Number(/^http:\/\/127\.0\.0\.1:(\d{1,5})$/.exec(slow)?.[1]);
if (port > 0 && port <= 65535) {
  const img = document.createElement('img');
  img.src = `http://127.0.0.1:${port}/page.html?n=unlock-popup-image&delay=4`;
  img.width = img.height = 1;
  document.body.appendChild(img);
}
