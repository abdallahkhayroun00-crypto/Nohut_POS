/// The usual kitchen words in the four languages (owner 2026-12-24:
/// "translate all in all languages"). Recipes are typed by people, in any of
/// these languages; a word that is in this list is shown in the language of
/// the reader, any other stays as it was typed. A general list, not what the
/// shop puts in its food: the recipes live in the cloud only.
library;

import 'tr.dart';

const _w = <(String, String, String, String)>[
  // Spices
  ('Tuz', 'Salt', 'Sel', 'ملح'), ('Karabiber', 'Black pepper', 'Poivre noir', 'فلفل أسود'), ('Beyaz biber', 'White pepper', 'Poivre blanc', 'فلفل أبيض'),
  ('Pul biber', 'Chilli flakes', 'Piment en flocons', 'رقائق فلفل حار'), ('İsot', 'Urfa chilli', 'Piment d’Urfa', 'فلفل أورفا'), ('Toz biber', 'Ground paprika', 'Paprika moulu', 'بابريكا مطحونة'),
  ('Kırmızı toz biber', 'Paprika', 'Paprika', 'بابريكا'), ('Kimyon', 'Cumin', 'Cumin', 'كمّون'), ('Kişniş', 'Coriander', 'Coriandre', 'كزبرة'), ('Kekik', 'Thyme', 'Thym', 'زعتر'),
  ('Sumak', 'Sumac', 'Sumac', 'سمّاق'), ('Nane', 'Mint', 'Menthe', 'نعناع'), ('Kuru nane', 'Dried mint', 'Menthe séchée', 'نعناع مجفف'), ('Zerdeçal', 'Turmeric', 'Curcuma', 'كركم'),
  ('Tarçın', 'Cinnamon', 'Cannelle', 'قرفة'), ('Yenibahar', 'Allspice', 'Piment de la Jamaïque', 'بهار حلو'), ('Karanfil', 'Cloves', 'Clou de girofle', 'قرنفل'), ('Zencefil', 'Ginger', 'Gingembre', 'زنجبيل'),
  ('Köri', 'Curry', 'Curry', 'كاري'), ('Zahter', 'Za’atar', 'Zaatar', 'زعتر مخلوط'), ('Baharat', 'Spice mix', 'Mélange d’épices', 'بهارات'), ('Susam', 'Sesame', 'Sésame', 'سمسم'),
  ('Çörek otu', 'Nigella seeds', 'Graines de nigelle', 'حبة البركة'), ('Limon tuzu', 'Citric acid', 'Acide citrique', 'ملح ليمون'), ('Şeker', 'Sugar', 'Sucre', 'سكر'),
  ('Karbonat', 'Baking soda', 'Bicarbonate de soude', 'كربونات'), ('Kabartma tozu', 'Baking powder', 'Levure chimique', 'بيكنغ باودر'), ('Maya', 'Yeast', 'Levure', 'خميرة'),
  // Vegetables, herbs, fruit
  ('Domates', 'Tomato', 'Tomate', 'طماطم'), ('Salatalık', 'Cucumber', 'Concombre', 'خيار'), ('Kıvırcık', 'Curly lettuce', 'Laitue frisée', 'خس مجعّد'), ('Marul', 'Lettuce', 'Laitue', 'خس'),
  ('Göbek marul', 'Iceberg lettuce', 'Laitue iceberg', 'خس آيسبرغ'), ('Maydanoz', 'Parsley', 'Persil', 'بقدونس'), ('Dereotu', 'Dill', 'Aneth', 'شبت'), ('Roka', 'Rocket', 'Roquette', 'جرجير'),
  ('Soğan', 'Onion', 'Oignon', 'بصل'), ('Yeşil soğan', 'Spring onion', 'Oignon vert', 'بصل أخضر'), ('Sarımsak', 'Garlic', 'Ail', 'ثوم'), ('Patates', 'Potato', 'Pomme de terre', 'بطاطا'),
  ('Patlıcan', 'Aubergine', 'Aubergine', 'باذنجان'), ('Köz patlıcan', 'Roasted aubergine', 'Aubergine grillée', 'باذنجان مشوي'), ('Biber', 'Pepper', 'Poivron', 'فليفلة'), ('Yeşil biber', 'Green pepper', 'Poivron vert', 'فليفلة خضراء'),
  ('Kırmızı biber', 'Red pepper', 'Poivron rouge', 'فليفلة حمراء'), ('Havuç', 'Carrot', 'Carotte', 'جزر'), ('Lahana', 'Cabbage', 'Chou', 'ملفوف'), ('Turp', 'Radish', 'Radis', 'فجل'),
  ('Turşu', 'Pickles', 'Cornichons', 'مخلل'), ('Zeytin', 'Olives', 'Olives', 'زيتون'), ('Limon', 'Lemon', 'Citron', 'ليمون'), ('Limon suyu', 'Lemon juice', 'Jus de citron', 'عصير ليمون'),
  ('Nar', 'Pomegranate', 'Grenade', 'رمان'), ('Ceviz', 'Walnuts', 'Noix', 'جوز'),
  // Pulses, grains, dairy
  ('Nohut', 'Chickpeas', 'Pois chiches', 'حمّص حب'), ('Haşlanmış nohut', 'Boiled chickpeas', 'Pois chiches cuits', 'حمّص مسلوق'), ('Bakla', 'Broad beans', 'Fèves', 'فول'), ('Mercimek', 'Lentils', 'Lentilles', 'عدس'),
  ('Un', 'Flour', 'Farine', 'طحين'), ('Nişasta', 'Starch', 'Amidon', 'نشا'), ('Bulgur', 'Bulgur', 'Boulgour', 'برغل'), ('Pirinç', 'Rice', 'Riz', 'أرز'), ('Ekmek', 'Bread', 'Pain', 'خبز'), ('Lavaş', 'Flatbread', 'Pain lavash', 'خبز لافاش'),
  ('Yoğurt', 'Yoghurt', 'Yaourt', 'لبن زبادي'), ('Süzme yoğurt', 'Strained yoghurt', 'Yaourt égoutté', 'لبنة'), ('Süt', 'Milk', 'Lait', 'حليب'), ('Tereyağı', 'Butter', 'Beurre', 'زبدة'), ('Peynir', 'Cheese', 'Fromage', 'جبنة'),
  ('Yumurta', 'Egg', 'Œuf', 'بيض'), ('Mayonez', 'Mayonnaise', 'Mayonnaise', 'مايونيز'), ('Ketçap', 'Ketchup', 'Ketchup', 'كاتشب'),
  // Oils, sauces, water
  ('Zeytinyağı', 'Olive oil', 'Huile d’olive', 'زيت زيتون'), ('Ayçiçek yağı', 'Sunflower oil', 'Huile de tournesol', 'زيت دوار الشمس'), ('Sıvı yağ', 'Oil', 'Huile', 'زيت'), ('Tahin', 'Tahini', 'Tahini', 'طحينة'),
  ('Nar ekşisi', 'Pomegranate molasses', 'Mélasse de grenade', 'دبس رمان'), ('Sirke', 'Vinegar', 'Vinaigre', 'خل'), ('Salça', 'Tomato paste', 'Concentré de tomate', 'معجون طماطم'), ('Acı sos', 'Hot sauce', 'Sauce piquante', 'صوص حار'),
  ('Su', 'Water', 'Eau', 'ماء'), ('Soğuk su', 'Cold water', 'Eau froide', 'ماء بارد'), ('Sıcak su', 'Hot water', 'Eau chaude', 'ماء ساخن'), ('Buz', 'Ice', 'Glace', 'ثلج'),
  // Dishes
  ('Falafel', 'Falafel', 'Falafel', 'فلافل'), ('Falafel harcı', 'Falafel mix', 'Pâte à falafel', 'خلطة الفلافل'), ('Falafel salatası', 'Falafel salad', 'Salade falafel', 'سلطة فلافل'), ('Humus', 'Hummus', 'Houmous', 'حمّص'),
  ('Babagannuş', 'Baba ghanoush', 'Baba ghanouj', 'بابا غنوج'), ('Mütebbel', 'Mutabbal', 'Moutabal', 'متبّل'), ('Tarator', 'Tarator', 'Tarator', 'طرطور'), ('Tabule', 'Tabbouleh', 'Taboulé', 'تبولة'), ('Fettuş', 'Fattoush', 'Fattouche', 'فتوش'),
  ('Tahin sos', 'Tahini sauce', 'Sauce tahini', 'صوص طحينة'), ('Sarımsaklı sos', 'Garlic sauce', 'Sauce à l’ail', 'صوص ثوم'), ('Salata', 'Salad', 'Salade', 'سلطة'), ('Sos', 'Sauce', 'Sauce', 'صوص'), ('Harç', 'Mix', 'Mélange', 'خلطة'), ('Hamur', 'Dough', 'Pâte', 'عجينة'),
  // How much and how
  ('Üst', 'Topping', 'Dessus', 'الوجه'), ('Alt', 'Base', 'Base', 'القاعدة'), ('Üzeri için', 'For the top', 'Pour le dessus', 'للوجه'), ('Kaşık', 'spoon', 'cuillère', 'ملعقة'), ('Kase', 'bowl', 'bol', 'زبدية'), ('Bardak', 'glass', 'verre', 'كأس'),
  ('Paket', 'pack', 'paquet', 'باكيت'), ('Büyük diş', 'large clove', 'grosse gousse', 'فص كبير'), ('Büyük', 'large', 'grand', 'كبير'), ('Küçük', 'small', 'petit', 'صغير'), ('Az', 'a little', 'un peu', 'قليل'), ('Biraz', 'a little', 'un peu', 'قليل'),
  ('Fazla', 'plenty', 'beaucoup', 'كثير'), ('Bol', 'plenty', 'beaucoup', 'كثير'), ('Orta', 'medium', 'moyen', 'وسط'), ('Ezme', 'crushed', 'écrasé', 'مهروس'), ('Soyulmuş', 'peeled', 'épluché', 'مقشّر'), ('Doğranmış', 'chopped', 'haché', 'مقطّع'),
  ('Rendelenmiş', 'grated', 'râpé', 'مبشور'), ('Haşlanmış', 'boiled', 'bouilli', 'مسلوق'), ('Kızarmış', 'fried', 'frit', 'مقلي'), ('Taze', 'fresh', 'frais', 'طازج'), ('Kuru', 'dried', 'séché', 'مجفف'),
  // Short steps
  ('Hepsini karıştırın', 'Mix everything', 'Mélangez le tout', 'اخلط الكل'), ('Hepsini karıştır', 'Mix everything', 'Mélangez le tout', 'اخلط الكل'), ('Karıştırılır', 'Mix', 'Mélanger', 'يُخلط'),
  ('Küçük küçük kesilir', 'Cut into small pieces', 'Couper en petits morceaux', 'يُقطَّع قطعاً صغيرة'), ('Ürünler küçük küçük kesilir', 'Everything is cut into small pieces', 'Tout est coupé en petits morceaux', 'تُقطَّع المكوّنات قطعاً صغيرة'),
  ('Buzdolabında saklayın', 'Keep in the fridge', 'Conserver au réfrigérateur', 'يُحفظ في الثلاجة'), ('Yıkayın', 'Wash', 'Laver', 'اغسل'), ('Süzün', 'Drain', 'Égoutter', 'صفِّ'),
];

String _low(String s) => s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase().trim();
/// Latin words typed with a capital I in English or French.
String _plain(String s) => s.replaceAll('İ', 'i').toLowerCase().trim();

final Map<String, int> _index = () {
  final out = <String, int>{};
  // Turkish first: "Sos" or "Humus" means the Turkish word.
  for (final (i, w) in _w.indexed) { out.putIfAbsent(_low(w.$1), () => i); }
  for (final (i, w) in _w.indexed) {
    for (final s in [w.$2, w.$3, w.$4]) { out.putIfAbsent(_plain(s), () => i); }
  }
  return out;
}();

/// [text] in the language of the app, as far as its words are known.
String recipeWord(String text, [AppLang? lang]) => _word(text, lang ?? appLang.value, 0) ?? text;

String? _word(String text, AppLang l, int depth) {
  final t = text.trim();
  if (t.isEmpty || depth > 5) return null;
  final i = _index[_low(t)] ?? _index[_plain(t)];
  if (i != null) {
    final w = _w[i], out = switch (l) { AppLang.tr => w.$1, AppLang.en => w.$2, AppLang.fr => w.$3, AppLang.ar => w.$4 };
    // As typed: capital or not.
    if (t.length < 2 || !RegExp('[A-Za-zÇĞİÖŞÜçğıöşüÀ-ÿŒœ]').hasMatch(t[0])) return out;
    final small = _low(t[0]) == t[0];
    return small ? '${_low(out[0])}${out.substring(1)}' : '${upperTrFor(l, out[0])}${out.substring(1)}';
  }
  String? parts(Pattern sep, String join) {
    if (!t.contains(sep)) return null;
    var found = false;
    final all = [for (final p in t.split(sep)) () {
      final x = _word(p, l, depth + 1);
      if (x != null) found = true;
      return x ?? p.trim();
    }()];
    return found ? all.join(join) : null;
  }
  if (t.contains('\n')) return parts('\n', '\n');
  final sentences = RegExp(r'\.\s+(?=\S)');
  if (t.contains(sentences) && !RegExp(r'^\d+\.\s').hasMatch(t)) {
    final s = parts(sentences, '. ');
    if (s != null) return s;
  }
  if (t.endsWith('.') || t.endsWith(':')) {
    final x = _word(t.substring(0, t.length - 1), l, depth + 1);
    return x == null ? null : '$x${t[t.length - 1]}';
  }
  // "1. baharat", "Harç (A)", "fazla (ezme)", "a / b", "a, b".
  final numbered = RegExp(r'^(\d+\.\s*)(.+)$').firstMatch(t);
  if (numbered != null) {
    final x = _word(numbered[2]!, l, depth + 1);
    return x == null ? null : '${numbered[1]}$x';
  }
  final note = RegExp(r'^(.+?)\s*\(([^()]+)\)$').firstMatch(t);
  if (note != null) {
    final a = _word(note[1]!, l, depth + 1), b = _word(note[2]!, l, depth + 1);
    return a == null && b == null ? null : '${a ?? note[1]} (${b ?? note[2]})';
  }
  return parts(' / ', ' / ') ?? parts(', ', l == AppLang.ar ? '، ' : ', ');
}

String upperTrFor(AppLang l, String s) => l == AppLang.tr ? upperTr(s) : s.toUpperCase();
