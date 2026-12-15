import { readFileSync } from "node:fs";

const DIR = new URL("../../vendor/mermaid/", import.meta.url);
const MAX = 50000;
let vendor;

const norm = (s) => s.replace(/\r\n?/g, "\n");
// HTML の script data 状態を壊す "</script" / "<!--" を JS 上等価な \x3C に置換
const safeScript = (s) => s.replace(/<(?=\/script|!--)/gi, "\\x3C");

function mermaidCodes(payload) {
  const set = new Set();
  for (const m of Array.isArray(payload?.marks) ? payload.marks : [])
    for (const f of Array.isArray(m?.figures) ? m.figures : [])
      if (f?.type === "mermaid" && typeof f.code === "string" && f.code.trim()) set.add(norm(f.code));
  return [...set];
}

function readVendor() {
  const js = readFileSync(new URL("mermaid.min.js", DIR), "utf8");
  const lic = readFileSync(new URL("LICENSE", DIR), "utf8");
  if (!js.includes("mermaid")) throw new Error("diagrams: vendor/mermaid/mermaid.min.js が不正です");
  return safeScript(`/*! mermaid 11.17.2 | vendor/mermaid/LICENSE\n${lic.replace(/\*\//g, "*\\/")}\n*/\n${js}\n`);
}

export function diagramScripts(payload) {
  const codes = mermaidCodes(payload);
  if (!codes.length) return [];
  vendor ??= readVendor();
  const json = JSON.stringify(codes).replace(/</g, "\\u003c");
  return [vendor, safeScript(`(${runtime})(${json},${MAX});`)].map(s => String(s).replace(/\r\n?/g, "\n"));
}

// ブラウザ側で実行（toString で埋め込むためモジュールスコープを参照しない）
function runtime(CODES, MAX) {
  "use strict";
  const mm = window.mermaid;
  if (!mm || typeof mm.render !== "function" || !document.body) return;
  const allowed = new Set(CODES);
  const norm = (s) => s.replace(/\r\n?/g, "\n");
  mm.initialize({
    startOnLoad: false, securityLevel: "strict", htmlLabels: false, flowchart: { htmlLabels: false },
    maxTextSize: MAX, maxEdges: 500, suppressErrorRendering: true, logLevel: 5,
    secure: ["secure", "securityLevel", "startOnLoad", "htmlLabels", "flowchart", "maxTextSize", "maxEdges",
      "suppressErrorRendering", "logLevel", "dompurifyConfig", "theme", "themeVariables", "themeCSS", "fontFamily",
      "altFontFamily", "fontSize", "look", "layout", "elk", "darkMode", "deterministicIds", "deterministicIDSeed",
      "arrowMarkerAbsolute", "legacyMathML", "forceLegacyMathML", "wrap"],
  });
  // 図側からの設定変更（%%{init}%% / frontmatter の config 等）は描画しない
  const denied = (c) => {
    if (/%%\s*\{/.test(c)) return true;
    const fm = /^---[ \t]*\n([\s\S]*?)\n---/.exec(c.trimStart());
    return !!fm && fm[1].split("\n").some((l) => l.trim() && !/^\s*title\s*:/.test(l));
  };
  const noExt = (s) => s.replace(/@import[^;]*;?/gi, "").replace(/url\s*\(\s*(?!['"]?\s*#)[^)]*\)/gi, "none");
  const clean = (text) => {
    const svg = new DOMParser().parseFromString(text, "text/html").body.firstElementChild;
    if (!svg || svg.localName !== "svg") return null;
    svg.querySelectorAll("script,iframe,object,embed,image,feImage,img,video,audio,source,picture,input,button,textarea,select,form,animate,set,animateMotion,animateTransform")
      .forEach((n) => n.remove());
    svg.querySelectorAll("a").forEach((a) => a.replaceWith(...a.childNodes));
    for (const n of [svg, ...svg.querySelectorAll("*")])
      for (const { name, value } of [...n.attributes]) {
        const k = name.toLowerCase();
        if (/^on|^(tabindex|contenteditable|autofocus|xml:base|src|srcset|action)$/.test(k) ||
            (/(^|:)href$/.test(k) && !value.trim().startsWith("#"))) n.removeAttribute(name);
        else if (/url\s*\(|@import/i.test(value)) n.setAttribute(name, noExt(value));
      }
    svg.querySelectorAll("style").forEach((s) => { s.textContent = noExt(s.textContent); });
    svg.setAttribute("width", "100%");
    svg.removeAttribute("height");
    Object.assign(svg.style, { maxWidth: "100%", height: "auto", display: "block" });
    return svg;
  };
  let seq = 0;
  let chain = Promise.resolve(document.fonts && document.fonts.ready).catch(() => {});
  const cache = new Map();
  const draw = async (code) => {
    const id = "padmm-" + ++seq;
    try {
      if ((await mm.parse(code, { suppressErrors: true })) === false) return null;
      return clean((await mm.render(id, code)).svg);
    } catch {
      return null;
    } finally {
      for (const x of [id, "d" + id, "i" + id]) document.getElementById(x)?.remove();
    }
  };
  const get = (code) => {
    if (!cache.has(code)) cache.set(code, (chain = chain.then(() => draw(code))));
    return cache.get(code);
  };
  const seen = new WeakMap();
  const scan = () => {
    for (const el of document.querySelectorAll("figure.figure .figbody[data-pad-mm]")) {
      const code = norm(el.getAttribute("data-pad-mm") ?? "");
      if (seen.get(el)?.code === code) continue;
      const tok = { code };
      seen.set(el, tok);
      if (!allowed.has(code) || code.length > MAX || denied(code)) continue;
      get(code).then((svg) => {
        if (!svg || seen.get(el) !== tok || !el.isConnected ||
            norm(el.getAttribute("data-pad-mm") ?? "") !== code) return;
        el.replaceChildren(document.importNode(svg, true));
      });
    }
  };
  new MutationObserver(scan).observe(document.body, {
    childList: true, subtree: true, attributes: true, attributeFilter: ["data-pad-mm"],
  });
  scan();
}
