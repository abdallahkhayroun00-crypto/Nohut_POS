// A phone alert in the language of the person who receives it (owner
// 2026-12-22). Alerts are stored in Turkish; the same rules as
// flutter_personel/lib/tr.dart: line by line, then between " · ", and names,
// dishes and guests' own words stay as they are.
import {rows} from "./alert_rows.mjs";

const at = {en: 0, fr: 1, ar: 2};
const months = {
  Oca: ["Jan", "janv.", "يناير"], Şub: ["Feb", "févr.", "فبراير"], Mar: ["Mar", "mars", "مارس"], Nis: ["Apr", "avr.", "أبريل"],
  May: ["May", "mai", "مايو"], Haz: ["Jun", "juin", "يونيو"], Tem: ["Jul", "juil.", "يوليو"], Ağu: ["Aug", "août", "أغسطس"],
  Eyl: ["Sep", "sept.", "سبتمبر"], Eki: ["Oct", "oct.", "أكتوبر"], Kas: ["Nov", "nov.", "نوفمبر"], Ara: ["Dec", "déc.", "ديسمبر"],
};
const hole = /\{(\d+)\}/g;
const escape = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const templates = Object.entries(rows).filter(([k]) => /\{\d+\}/.test(k)).map(([k, v]) => ({
  re: new RegExp(`^${k.split(/\{\d+\}/).map(escape).join("(.*?)")}$`, "s"),
  holes: [...k.matchAll(hole)].map((m) => m[1]), size: k.replace(hole, "").length, v,
})).sort((a, b) => b.size - a.size);

function find(text, l, depth) {
  if (!/\p{L}/u.test(text)) return text;
  if (Object.hasOwn(rows, text)) return rows[text][l];
  if (depth > 6) return null;
  for (const sep of ["\n", " · "]) {
    if (!text.includes(sep)) continue;
    const parts = text.split(sep).map((p) => [p, find(p, l, depth + 1)]);
    return parts.some(([, t]) => t !== null) ? parts.map(([p, t]) => t ?? p).join(sep) : null;
  }
  const words = text.match(/\p{L}+/gu);
  if (words.every((w) => Object.hasOwn(months, w))) return text.replace(/\p{L}+/gu, (w) => months[w][l]);
  for (const t of templates) {
    const hit = t.re.exec(text);
    if (!hit) continue;
    const args = Object.fromEntries(t.holes.map((h, i) => [h, hit[i + 1]]));
    return t.v[l].replace(hole, (_, h) => find(args[h], l, depth + 1) ?? args[h]);
  }
  if (text.includes(", ")) {
    const parts = text.split(", ").map((p) => find(p, l, depth + 1));
    if (parts.every((p) => p !== null)) return parts.join(l === 2 ? "، " : ", ");
  }
  return null;
}

export function alertText(text, lang) {
  const s = String(text ?? "");
  return Object.hasOwn(at, lang) ? find(s, at[lang], 0) ?? s : s;
}

/** What the service worker of the phone app shows. */
export const alertPayload = (m) => JSON.stringify({
  title: alertText(m.title, m.lang), body: alertText(m.body, m.lang), tag: m.id, lang: m.lang ?? "tr",
});
