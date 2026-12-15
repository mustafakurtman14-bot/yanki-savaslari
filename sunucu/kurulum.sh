#!/bin/bash
# Yankı Savaşları çevrimiçi sunucusu: kendi sunucunda (VPS, Ubuntu 24.04) kurulum.
#
# Kullanım (sunucuya root olarak girince, tek satır):
#   curl -fsSL https://raw.githubusercontent.com/mustafakurtman14-bot/yanki-savaslari/main/sunucu/kurulum.sh | bash -s -- ALANADI
# ALANADI isteğe bağlı (örnek: oyun.ornek.com). Verilirse güvenli bağlantı
# (https, wss) kendiliğinden kurulur; tarayıcı ve iPhone sürümü bunu ister.
# Verilmezse sunucu düz http/ws ile 80. kapıdan çalışır (bilgisayar ve Android
# için yeter). Sonradan alan adı eklemek için betiği alan adıyla yeniden çalıştır.
#
# Ne yapar:
#  - "yanki" adında ayrı, yetkisiz bir kullanıcı ve /opt/yanki klasörü açar.
#  - Sunucu programını herkese açık güncelleme deposundan indirir.
#  - Sistem açılınca kendiliğinden başlayan bir hizmet kurar (yanki-sunucu).
#    Sunucu yeni sürüm görünce ve kimse oynamıyorken kapanır; hizmet onu
#    birkaç saniye içinde en yeni sürümle yeniden açar.
#  - Caddy'yi kurar: dışarıdan gelen bağlantıyı sunucuya aktarır, alan adı
#    varsa sertifikayı kendisi alır ve yeniler.
# İki kez çalıştırılırsa bozulmaz. Parola ya da anahtar istemez, saklamaz.

set -euo pipefail

ALAN="${1:-}"
DEPO="https://raw.githubusercontent.com/mustafakurtman14-bot/yanki-savaslari/main/sunucu"
KLASOR=/opt/yanki
IC_KAPI=8080

if [ "$(id -u)" -ne 0 ]; then
	echo "Bu betik root olarak çalışmalı. Başına sudo koyup yeniden dene."
	exit 1
fi

echo "1/5: Gerekli paketler kuruluyor..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q curl ca-certificates
if ! apt-get install -y -q caddy; then
	# Ubuntu deposunda yoksa Caddy'nin kendi deposundan
	apt-get install -y -q debian-keyring debian-archive-keyring apt-transport-https gnupg
	curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
	curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt >/etc/apt/sources.list.d/caddy-stable.list
	apt-get update -q
	apt-get install -y -q caddy
fi

echo "2/5: Kullanıcı ve klasör hazırlanıyor..."
id yanki >/dev/null 2>&1 || useradd --system --home-dir "$KLASOR" --shell /usr/sbin/nologin yanki
mkdir -p "$KLASOR"

cat >"$KLASOR/baslat.sh" <<EOF
#!/bin/bash
# Her açılışta en yeni sunucuyu indirir; indirilemezse eldekiyle açılır.
cd "$KLASOR"
if curl -fsSL --max-time 120 -o yanki-sunucu-linux.yeni "$DEPO/yanki-sunucu-linux"; then
	chmod +x yanki-sunucu-linux.yeni
	mv -f yanki-sunucu-linux.yeni yanki-sunucu-linux
else
	rm -f yanki-sunucu-linux.yeni
	echo "yeni sunucu indirilemedi, eldeki kullanılıyor"
fi
export PORT=$IC_KAPI
export YANKI_DINLE=127.0.0.1
exec ./yanki-sunucu-linux
EOF
chmod +x "$KLASOR/baslat.sh"
chown -R yanki:yanki "$KLASOR"

echo "3/5: Sunucu hizmeti kuruluyor..."
cat >/etc/systemd/system/yanki-sunucu.service <<EOF
[Unit]
Description=Yanki Savaslari cevrimici sunucusu
After=network-online.target
Wants=network-online.target

[Service]
User=yanki
Group=yanki
WorkingDirectory=$KLASOR
ExecStart=$KLASOR/baslat.sh
Restart=always
RestartSec=3
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=$KLASOR
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable yanki-sunucu >/dev/null
systemctl restart yanki-sunucu

echo "4/5: Bağlantı (Caddy) ayarlanıyor..."
if [ -n "$ALAN" ]; then
	cat >/etc/caddy/Caddyfile <<EOF
$ALAN {
	reverse_proxy 127.0.0.1:$IC_KAPI
}
EOF
else
	cat >/etc/caddy/Caddyfile <<EOF
:80 {
	reverse_proxy 127.0.0.1:$IC_KAPI
}
EOF
fi
systemctl enable caddy >/dev/null
systemctl restart caddy

if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
	ufw allow 80/tcp >/dev/null
	ufw allow 443/tcp >/dev/null
fi

echo "5/5: Denetleniyor..."
ok=""
for i in $(seq 1 30); do
	if curl -fs --max-time 3 "http://127.0.0.1:$IC_KAPI/" >/dev/null; then
		ok=1
		break
	fi
	sleep 2
done
IP=$(curl -fs --max-time 5 https://api.ipify.org || hostname -I | awk '{print $1}')
echo
if [ -z "$ok" ]; then
	echo "SORUN: sunucu açılmadı. Şu komutun çıktısını Claude'a gönder:"
	echo "  journalctl -u yanki-sunucu -n 30 --no-pager"
	exit 1
fi
echo "TAMAM: Yankı Savaşları sunucusu çalışıyor."
if [ -n "$ALAN" ]; then
	echo "Oyunların adresi: wss://$ALAN/ws"
	echo "Alan adının bu sunucunun adresine ($IP) yönlendirilmiş olması gerekir; sertifika birkaç dakikada alınır."
else
	echo "Oyunların adresi: ws://$IP/ws"
	echo "Tarayıcı ve iPhone için bir alan adı alınca betiği alan adıyla yeniden çalıştır."
fi
echo "Bu satırları Claude'a gönder; oyunları yeni sunucuya o yönlendirir."
