// Tiny DOM helpers shared by every builder and renderer.
  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function svgEl(pathMarkup) {
    const s = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    s.setAttribute("viewBox", "0 0 24 24");
    s.setAttribute("fill", "none");
    s.setAttribute("stroke", "currentColor");
    s.innerHTML = pathMarkup;
    return s;
  }

  const $ = (id) => document.getElementById(id);

  let toastTimer = null;
  function showToast(msg, kind = "ok") {
    const t = $("ryvoToast");
    if (!t) return;
    t.textContent = msg;
    t.className = "ryvo-toast show " + kind;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      t.className = "ryvo-toast";
    }, kind === "err" ? 3200 : 2000);
  }

