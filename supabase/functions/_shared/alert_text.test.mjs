import test from "node:test";
import assert from "node:assert/strict";
import {alertPayload, alertText} from "./alert_text.mjs";
import {rows} from "./alert_rows.mjs";

test("an order alert in the receiver's language; dishes and names stay", () => {
  assert.equal(alertText("Yeni sipariş · Masa 4", "en"), "New order · Table 4");
  assert.equal(alertText("Trendyol Go · Yeni sipariş 9001", "fr"), "Trendyol Go · Nouvelle commande 9001");
  assert.equal(alertText("2× Falafel Dürüm\n– Çıkar: Soğan, Turşu\nMüşteri notu: Zil çalmayın\nToplam 320,00 ₺ · Teslimat", "ar"),
    "2× Falafel Dürüm\n– بدون: بصل، مخلل\nملاحظة الزبون: Zil çalmayın\nالمجموع 320,00 ₺ · توصيل");
});
test("staff and money alerts", () => {
  assert.equal(alertText("Test Personel avans aldı · 500 ₺", "en"), "Test Personel took an advance · 500 ₺");
  assert.equal(alertText("Giriş 14:30. Çıktıysanız Ana Sayfa’da Çıkış › Saat seç ile yazın.", "ar").includes("14:30"), true);
  assert.equal(alertText("14 Ara – 20 Ara", "fr"), "14 déc. – 20 déc.");
  assert.equal(alertText("A: 40 sa 30 dk · 5.000 ₺ · Ödenmedi (son ödeme: Nakit)\nÖdenecek 5.000 ₺. Haftalık Maaş Ödemeleri’nde Nakit veya IBAN havale olarak işaretleyin.", "en")
    .startsWith("A: 40 h 30 min · 5.000 ₺ · Unpaid (last paid by: Cash)\nTo pay: 5.000 ₺."), true);
});
test("late order, end of day and a part of a purchase", () => {
  assert.equal(alertText("Sipariş gecikti · Masa 3", "fr"), "Commande en retard · Table 3");
  assert.equal(alertText("22 dk · 145 ₺\n1× Falafel Dürüm", "en"), "22 min · 145 ₺\n1× Falafel Dürüm");
  assert.equal(alertText("Satış 4.250 ₺ · 18 sipariş\nNakit 1.200 ₺\nKart 2.300 ₺\nOnline 750 ₺ · 3 sipariş\nÖdenmemiş sipariş yok", "fr"),
    "Ventes 4.250 ₺ · 18 commandes\nEspèces 1.200 ₺\nCarte 2.300 ₺\nEn ligne 750 ₺ · 3 commandes\nAucune commande impayée");
  assert.equal(alertText("Syn Personel parasının bir kısmını aldı · 100 ₺", "en"), "Syn Personel received part of the money · 100 ₺");
});
test("Turkish, unknown languages and unknown texts are not touched", () => {
  for (const l of ["tr", undefined, "de", "constructor"]) assert.equal(alertText("Yeni Yorum · Google", l), "Yeni Yorum · Google");
  assert.equal(alertText("4.5 ★ Çok güzel", "en"), "4.5 ★ Çok güzel");
  assert.deepEqual(JSON.parse(alertPayload({title: "Yeni Yorum", body: null, id: "x", lang: "ar"})), {title: "تقييم جديد", body: "", tag: "x", lang: "ar"});
});
test("every row has three languages, the same values and digits 0-9", () => {
  for (const [k, v] of Object.entries(rows)) {
    assert.equal(v.length, 3, k);
    const holes = (s) => (s.match(/\{\d+\}/g) ?? []).sort().join();
    for (const t of v) { assert.equal(holes(t), holes(k), k); assert.doesNotMatch(t, /[٠-٩]/, k); }
  }
});
