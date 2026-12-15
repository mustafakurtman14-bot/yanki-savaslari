#!/bin/bash
# Yankı Savaşları çevrimiçi sunucusu: Ubuntu sunucuya tek komutla kurulum.
#
# Kullanım (sunucuda root olarak):
#   curl -fsSL https://raw.githubusercontent.com/mustafakurtman14-bot/yanki-savaslari/main/sunucu/kur.sh | bash
#
# Ne yapar:
#  - Sunucu programını (yanki-sunucu-linux) güncelleme deposundan indirir,
#    systemd hizmeti olarak kurar: kapanırsa kendiliğinden açılır, her açılışta
#    en yeni sürümü indirir (sunucu yeni sürüm görünce boştayken kendini kapatır).
#  - Caddy kurar: https ve wss için ücretsiz sertifikayı kendisi alır.
#    Alan adı gerekmez; adres <ip-tireli>.sslip.io olur.
#  - Sunucu programı yalnızca 127.0.0.1:8080'i dinler; dışarıya Caddy açılır.
# İki kez çalıştırılırsa bozulmaz. En sonda oyunun kullanacağı adresi yazar.
set -euo pipefail

DEPO="https://raw.githubusercontent.com/mustafakurtman14-bot/yanki-savaslari/main/sunucu"

if [ "$(id -u)" != "0" ]; then
	echo "HATA: root olarak çalıştırın (sudo bash)."
	exit 1
fi

echo "== 1/5 Paketler kuruluyor"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y -q >/dev/null
apt-get install -y -q curl ca-certificates >/dev/null

IP="$(curl -4 -fsS --max-time 15 https://api.ipify.org || true)"
if [ -z "$IP" ]; then
	IP="$(hostname -I | tr ' ' '\n' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -1)"
fi
if [ -z "$IP" ]; then
	echo "HATA: sunucunun IPv4 adresi bulunamadı."
	exit 1
fi
ALAN="${IP//./-}.sslip.io"
echo "   IPv4 adresi: $IP, alan: $ALAN"

echo "== 2/5 Yankı sunucusu kuruluyor"
id yanki >/dev/null 2>&1 || useradd --system --home /opt/yanki --shell /usr/sbin/nologin yanki
mkdir -p /opt/yanki
cat >/opt/yanki/indir.sh <<EOF
#!/bin/bash
# Her açılışta en yeni sunucuyu indirir; indirilemezse eldekiyle açılır.
cd /opt/yanki
if curl -fsSL --max-time 120 -o yeni "$DEPO/yanki-sunucu-linux" && [ -s yeni ]; then
	chmod +x yeni && mv -f yeni yanki-sunucu-linux
else
	rm -f yeni
fi
[ -x yanki-sunucu-linux ]
EOF
chmod +x /opt/yanki/indir.sh
chown -R yanki:yanki /opt/yanki
sudo -u yanki /opt/yanki/indir.sh

cat >/etc/systemd/system/yanki.service <<'EOF'
[Unit]
Description=Yanki Savaslari cevrimici sunucusu
After=network-online.target
Wants=network-online.target

[Service]
User=yanki
WorkingDirectory=/opt/yanki
Environment=PORT=8080
Environment=YANKI_DINLE=127.0.0.1
ExecStartPre=/opt/yanki/indir.sh
ExecStart=/opt/yanki/yanki-sunucu-linux
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable yanki >/dev/null 2>&1
systemctl restart yanki

echo "== 3/5 Caddy (https) kuruluyor"
if ! command -v caddy >/dev/null 2>&1; then
	apt-get install -y -q caddy >/dev/null 2>&1 || true
fi
if ! command -v caddy >/dev/null 2>&1; then
	# Ubuntu deposunda yoksa resmi sürümü indir
	tmp="$(mktemp -d)"
	curl -fsSL --max-time 300 -o "$tmp/c.tgz" https://github.com/caddyserver/caddy/releases/download/v2.8.4/caddy_2.8.4_linux_amd64.tar.gz
	tar -xzf "$tmp/c.tgz" -C "$tmp" caddy
	install -m 755 "$tmp/caddy" /usr/local/bin/caddy
	rm -rf "$tmp"
	id caddy >/dev/null 2>&1 || useradd --system --home /var/lib/caddy --create-home --shell /usr/sbin/nologin caddy
	mkdir -p /etc/caddy
	cat >/etc/systemd/system/caddy.service <<'EOF'
[Unit]
Description=Caddy
After=network-online.target
Wants=network-online.target

[Service]
User=caddy
Group=caddy
ExecStart=/usr/local/bin/caddy run --environ --config /etc/caddy/Caddyfile
ExecReload=/usr/local/bin/caddy reload --config /etc/caddy/Caddyfile
Restart=always
AmbientCapabilities=CAP_NET_BIND_SERVICE
Environment=HOME=/var/lib/caddy

[Install]
WantedBy=multi-user.target
EOF
	systemctl daemon-reload
fi
cat >/etc/caddy/Caddyfile <<EOF
$ALAN {
	reverse_proxy 127.0.0.1:8080
}
EOF
systemctl enable caddy >/dev/null 2>&1
systemctl restart caddy

echo "== 4/5 Güvenlik duvarı"
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
	ufw allow 22/tcp >/dev/null
	ufw allow 80/tcp >/dev/null
	ufw allow 443/tcp >/dev/null
	echo "   ufw: 22, 80, 443 açıldı"
else
	echo "   ufw kapalı, bir şey yapılmadı"
fi

echo "== 5/5 Denetim (sertifika bir dakika sürebilir)"
ok=""
for i in $(seq 1 30); do
	if out="$(curl -fsS --max-time 10 "https://$ALAN/" 2>/dev/null)"; then
		ok=1
		echo "   $out"
		break
	fi
	sleep 5
done
if [ -z "$ok" ]; then
	echo "UYARI: https://$ALAN/ henüz yanıt vermedi."
	echo "   yanki: $(systemctl is-active yanki), caddy: $(systemctl is-active caddy)"
	echo "   Firmanın panelinde 80 ve 443 portları kapalı olabilir. Ayrıntı: journalctl -u caddy -n 30"
	exit 2
fi
echo
echo "KURULUM TAMAM"
echo "ADRES: https://$ALAN"
