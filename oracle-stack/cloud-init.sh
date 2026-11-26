#!/bin/bash
# IRIX STUDIO AI - preparação do servidor (Oracle Cloud, Ubuntu 24.04 ARM)
# TROQUE A SENHA ABAIXO ANTES DE COLAR (só letras e números, mínimo 10)
SENHA="TroqueEstaSenha123"
USUARIO="irix"

exec > /var/log/irix-setup.log 2>&1
set -x
export DEBIAN_FRONTEND=noninteractive

# portas 80 e 443 no firewall interno do Ubuntu da Oracle
iptables -I INPUT -p tcp --dport 80 -j ACCEPT
iptables -I INPUT -p tcp --dport 443 -j ACCEPT
netfilter-persistent save || true

# memória extra (swap de 4 GB) para picos de renderização
if [ ! -f /swapfile ]; then
  fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

apt-get update
apt-get install -y python3 python3-venv python3-pip ffmpeg unzip curl
apt-get install -y caddy || {
  apt-get install -y debian-keyring debian-archive-keyring apt-transport-https gpg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update && apt-get install -y caddy
}

mkdir -p /opt/irix/uploads /opt/irix/app
IP=$(curl -s https://api.ipify.org)
DOMINIO="$(echo "$IP" | tr . -).sslip.io"
echo "$DOMINIO" > /opt/irix/dominio.txt
HASH=$(caddy hash-password --plaintext "$SENHA")

cat > /etc/caddy/Caddyfile <<CADDY
$DOMINIO {
	basicauth {
		$USUARIO $HASH
	}
	reverse_proxy 127.0.0.1:8000
}
CADDY

# página de envio: recebe o pacote .zip do IRIX e instala
cat > /opt/irix/bootstrap.py <<'PY'
import html, os, shutil, subprocess, zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
BASE = "/opt/irix"
PAGE = """<!doctype html><html lang=pt-br><meta name=viewport content="width=device-width,initial-scale=1">
<title>IRIX STUDIO AI</title><style>body{font-family:-apple-system,sans-serif;background:#0b1020;color:#eef;padding:24px;max-width:560px;margin:auto}
button,input{font-size:17px}button{background:#2f6bff;color:#fff;border:0;border-radius:10px;padding:12px 18px}
pre{white-space:pre-wrap;background:#141a33;padding:12px;border-radius:8px;font-size:12px}</style>
<h2>IRIX STUDIO AI</h2><p>Servidor pronto. Envie o pacote <b>.zip</b> do IRIX para instalar ou atualizar.</p>
<input type=file id=f accept=".zip"><p><button onclick=up()>Enviar e instalar</button></p><p id=s></p><pre id=l>%s</pre>
<script>
function up(){const f=document.getElementById('f').files[0];if(!f)return;const s=document.getElementById('s');
const x=new XMLHttpRequest();x.open('PUT','/upload');x.upload.onprogress=e=>{s.textContent='Enviando '+Math.round(100*e.loaded/e.total)+'%%'};
x.onload=()=>{s.textContent=x.responseText;setTimeout(()=>location.reload(),3000)};x.onerror=()=>{s.textContent='Falha no envio'};x.send(f)}
setInterval(()=>fetch('/log').then(r=>r.text()).then(t=>document.getElementById('l').textContent=t),5000)
</script></html>"""
def log():
    p = os.path.join(BASE, "install.log")
    return open(p, encoding="utf-8", errors="replace").read()[-6000:] if os.path.exists(p) else "Nenhuma instalação ainda."
class H(BaseHTTPRequestHandler):
    def _send(self, code, body, ctype="text/html; charset=utf-8"):
        b = body.encode(); self.send_response(code); self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        if self.path == "/log": return self._send(200, log(), "text/plain; charset=utf-8")
        self._send(200, PAGE % html.escape(log()))
    def do_PUT(self):
        if self.path != "/upload": return self._send(404, "não encontrado")
        n = int(self.headers.get("Content-Length", 0)); dst = os.path.join(BASE, "uploads", "pacote.zip")
        with open(dst, "wb") as out:
            while n > 0:
                chunk = self.rfile.read(min(n, 1 << 20))
                if not chunk: break
                out.write(chunk); n -= len(chunk)
        if not zipfile.is_zipfile(dst): return self._send(400, "O arquivo não é um .zip válido.")
        new = os.path.join(BASE, "app.new"); shutil.rmtree(new, ignore_errors=True)
        zipfile.ZipFile(dst).extractall(new)
        shutil.rmtree(os.path.join(BASE, "app"), ignore_errors=True); os.rename(new, os.path.join(BASE, "app"))
        inst = [os.path.join(r, "install_server.sh") for r, d, f in os.walk(os.path.join(BASE, "app")) if "install_server.sh" in f]
        if inst:
            subprocess.Popen(["bash", inst[0]], stdout=open(os.path.join(BASE, "install.log"), "w"), stderr=subprocess.STDOUT, start_new_session=True)
            return self._send(200, "Recebido. Instalando, acompanhe abaixo.")
        open(os.path.join(BASE, "install.log"), "w").write("Pacote recebido, mas ele ainda não é a versão para servidor (falta install_server.sh).\n")
        self._send(200, "Recebido.")
    def log_message(self, *a): pass
ThreadingHTTPServer(("127.0.0.1", 8000), H).serve_forever()
PY

cat > /etc/systemd/system/irix.service <<'SVC'
[Unit]
Description=IRIX STUDIO AI
After=network.target
[Service]
ExecStart=/usr/bin/python3 /opt/irix/bootstrap.py
Restart=always
[Install]
WantedBy=multi-user.target
SVC

systemctl daemon-reload
systemctl enable --now irix.service
systemctl restart caddy
echo "PRONTO: https://$DOMINIO"
