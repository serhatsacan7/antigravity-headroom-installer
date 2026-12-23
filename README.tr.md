# Headroom for Antigravity

[English](README.md) | **Türkçe**

**Google Antigravity için eksiksiz Headroom kurulum, yapılandırma, doğrulama ve temizleme akışı.**

Headroom for Antigravity, Google Antigravity'yi yerel bir bağlam sıkıştırma proxy'si ve MCP sunucusu olan [Headroom](https://github.com/headroomlabs-ai/headroom)'a bağlayan bir macOS kurulum aracıdır. Antigravity agent'ı büyük JSON, log ve komut çıktılarını sıkıştırıp gerektiğinde aslını geri alabilir.

**Ne yapmaz:** Antigravity trafiğini otomatik sıkıştırmaz ve model isteklerini proxy'den geçirmez. Agent araçları yalnızca gerektiğinde çağırır.

Bağımsız bir projedir; Google veya Headroom Labs ile bağlantısı yoktur. Ayrıntılı belge [İngilizce README](README.md) dosyasındadır.

## Gereksinimler

- Masaüstü oturumu açık bir macOS hesabı
- Python 3.8+ (`xcode-select --install`)
- `headroom` CLI veya onu kurabilmek için [uv](https://docs.astral.sh/uv/getting-started/installation/) (yaklaşık 700 MB)

## Kurulum

```zsh
git clone https://github.com/serhatsacan7/headroom-for-antigravity.git
cd headroom-for-antigravity
./install.sh --dry-run --language tr   # planı gösterir, hiçbir şeyi değiştirmez
./install.sh --language tr             # her değişiklikten önce sorar
```

Ardından Antigravity'yi yeniden başlatın. Kurulumu istediğiniz an `./doctor.sh` ile denetleyebilirsiniz. `--language tr` yazmazsanız `GEMINI.md` kuralları İngilizce kurulur. Komut çıktıları İngilizcedir.

## v1.0.x sürümünden yükseltme

`git pull` ve `./install.sh` yeterlidir; mevcut Türkçe kurallarınız korunur. İngilizceye geçmek için `./install.sh --language en` çalıştırın. Araç önce sorar ve yalnızca kendi eklediği bölümü değiştirir.

## Ne zaman işe yarar?

Büyük ve tekrarlı içeriğin yerini bundan sonra sıkıştırılmış hâli alacaksa: devir notu, not dosyası veya uzun bir işin sonraki adımları gibi. Bir kez gereken içerikte işe yaramaz: `headroom_compress` içeriğin tamamını argüman olarak alır, bu da token harcar ve sohbette zaten bulunan metni silmez.

Sıkıştırılmış metinde satırlar eksik olabilir. Headroom aslını yerelde saklar (varsayılan olarak yaklaşık bir saat) ve `headroom_retrieve` ile geri verir.

## Kaldırma

```zsh
./uninstall.sh --dry-run
./uninstall.sh
```

Yalnızca kurulum aracının eklediklerini kaldırır. Sonradan düzenlediğiniz veya sizin eklediğiniz bölümler korunur. Headroom CLI, `~/.headroom` verileri ve yedekler silinmez.

## Lisans

[MIT](LICENSE)
