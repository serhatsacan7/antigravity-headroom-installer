## Headroom MCP Kullanım Kuralı

1. Yeni konuşmalarda Headroom MCP araçlarını gerektiğinde kullan. Her mesajda veya küçük içeriklerde gereksiz sıkıştırma çağrısı yapma.
2. Büyük ve tekrarlı JSON, yapılandırılmış log, terminal çıktısı, tablo ve benzeri içeriklerde öncelikle `headroom_compress` kullan.
3. Uygun olduğunda `router:smart_crusher` gibi kayıpsız yapısal sıkıştırma yöntemlerini tercih et.
4. Kaynak kodu, hata mesajlarını, stack trace'leri, güvenlik bilgilerini, kullanıcı talimatlarını ve önemli mimari kararları anlam kaybına uğratacak şekilde sıkıştırma.
5. Sıkıştırılmış içeriğin hash değerini koru. Orijinal içeriğin gerektiği durumlarda `headroom_retrieve` ile geri al.
6. Sıkıştırma öncesi ve sonrası token sayılarını değerlendir. Tasarruf sağlamayan işlemleri tekrarlama.
7. Sıkıştırma sonucunu doğrulamadan içeriğin kayıpsız olduğunu iddia etme.
8. Önemli proje bağlamını gereksiz yere tekrar üretme veya uzun çıktıları konuşmaya tekrar tekrar taşıma.
9. Headroom araçlarının mevcut bağlantısını ve proxy yapılandırmasını değiştirme.
10. MCP araçları kullanılabilir değilse bunu açıkça bildir; sıkıştırma yapılmış gibi davranma.
