# V2.0 Full Cloud — kurulum ve geri dönüş kontrolü

Bu belge aday sürüm içindir. Full Cloud kabulü tamamlanmadan kararlı sürüm
duyurusu değildir. Gerçek restoran verisinin buluta aktarımı ayrı yetkilendirme
ve KVKK kapısına tabidir. Mevcut Cloudflare adresleri ve Supabase korunur.

## Kurulumdan önce

1. Yalnızca onaylanan GitHub Release içindeki Setup/APK dosyalarını alın.
   `release-source.json` içindeki commit/tag bilgisini onaylanan adayla
   karşılaştırın. `SHA256SUMS.txt` içindeki dosya özetleriyle karşılaştırın:

   ```powershell
   Get-FileHash -LiteralPath '.\Nohut-POS-Setup-v2.0.0-rc.1.exe' -Algorithm SHA256
   ```

   Örnek dosya adı yerine indirdiğiniz gerçek dosyayı kullanın. Özet uyuşmazsa
   çalıştırmayın. Özet bütünlük kanıtıdır; imzalı yayıncı kanıtı değildir.
2. Windows içindeki Yedekleme & Geri Yükleme ile yeni, doğrulanmış şifreli yedek
   alın. Kurtarma anahtarının ayrı güvenli kopyasını ve yedeği başka yerde tutun.
   Anahtarı GitHub'a veya destek mesajına yazmayın.
3. Bekleyen ödeme/terminal/baskı işlemlerini kontrol edin; POS'u normal kapatın.
   Eski kurulum dosyası, sürüm ve yedek kimliğini kaydedin. Veritabanı, WAL,
   kimlik kasası veya eski yedekleri silmeyin.

## Windows güncellemesi

Setup'ı mevcut POS'un kurulduğu Windows hesabıyla çalıştırın. Mevcut uygulama
dizinini kullanın. Veriler uygulama klasöründen ayrıdır; yeni kurulum ilk
açılışta eski sipariş/ödeme/geçmişi göstermelidir. Ana sürümden daha eski bir
Setup'a zorla dönüş yapmayın; kurucu sürüm düşürmeyi reddeder.

İlk açılışta eski sipariş sayıları, Nakit/Kart tahsilatlar, açık hesaplar, iade
geçmişi ve maaş bakiyelerini güncelleme öncesiyle karşılaştırın. Yazıcı ve
entegrasyon ayarlarını doğrulayın; eski fişlerin kendiliğinden tekrar
basılmadığını kontrol edin. Bulut bağlantısı kurulmamışsa kurulu gibi
göstermeyin. İlk Senkronizasyon yalnız güvenli ön yetkilendirmesi tamamlanmış
Windows kurulumundan kullanılmalıdır.

Defender uyarısı varsa korumayı kapatmayın, istisna eklemeyin, karantinadan
zorla geri almayın. Algılama adı, dosya yolu, SHA-256, sürüm ve Protection
History zamanı ile inceleme kaydı oluşturun; gizli anahtar/veri paylaşmayın.

## Android ve iPhone

Personel ve Yönetici APK'ları farklı uygulamalardır. Mevcut uygulamanın üzerine
kalıcı aynı sertifikayla imzalanmış APK kurulmalıdır. İmza uyuşmazsa uygulamayı
verileriyle silmek yerine önce sürüm/sertifika sorununu inceleyin.

iPhone restoran içinde Windows LAN tarayıcı uygulamasını, dışarıda mevcut
Cloudflare PWA'yı kullanır (bu ağda gerekirse VPN). Gerçek cihazda giriş,
yetkiler, çevrimdışı/eski veri göstergeleri ve yeniden bağlantı ayrıca
doğrulanır. TEST uygulamaları restoran hesabı/verisi için kullanılmaz.

## Güvenli kurtarma

Bir sorun halinde yeni satışları ve sürüm/veri farkını kaydedin. Güncel verinin
ayrıca doğrulanmış yedeğini alın; eski yedeği doğrudan açık veritabanının
üzerine kopyalamayın. Windows uygulamasının doğrulamalı geri yükleme akışını
kullanın. Geri yükleme, mevcut veritabanı için güvenlik kopyası tutmalıdır.

Geri yüklenmiş geçmiş baskı veya platform eylemleri yeniden çalıştırılmaz.
Bulut ve uzaktan komutlar, otorite/epoch uzlaştırması tamamlanana kadar
engellenmiş kalmalıdır. İnterneti açmak bu kontrolü kaldırmaz. Başka Windows
hesabı/PC'de DPAPI sırlarının otomatik taşındığını varsaymayın; gerektiğinde
onaylı yeniden kurulum/yetkilendirme yapın. Mevcut güvenlik kopyalarını silmeyin.

## Fiziksel kabul kaydı

- [ ] Setup hash, yayıncı imza durumu ve Defender sonucu kayıtlı.
- [ ] Temiz kurulum, gerçek eski sürümden yükseltme ve kaldır/yeniden kur
      veriyi/kimlik kasasını koruyor.
- [ ] İkinci Windows hesabı/PC'de kurtarma anahtarıyla doğrulanmış geri yükleme.
- [ ] Nakit/Kart, bölünmüş hesap, iade ve maaş geçmişi aynı; mükerrer işlem yok.
- [ ] İki gerçek Android uygulaması ve iPhone LAN/PWA doğrulandı.
- [ ] Yazıcı/InPOS fiziksel testleri ayrı izin kapsamında yapıldı.
- [ ] Full Cloud, güvenlik, görsel kabul ve KVKK/yapılandırma kapıları tamamlandı.

Kutular gerçek kanıt oluşana kadar boş kalır. CI bu fiziksel testlerin yerine
geçmez; taslak Release'in varlığı yayın onayı değildir.
