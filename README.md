# Railway Debian SSH via Tailscale

Container Debian tanpa GUI untuk Railway. Akses SSH lewat tunnel Tailscale
(userspace networking, jadi tidak butuh `/dev/net/tun` atau port publik Railway).

Isi image:

- Debian 13 slim, `apt update && apt full-upgrade`
- OpenSSH server, **login hanya `root`**
- **Password root random**, dibuat saat container start dan dicetak di log
- Node.js 24 LTS + npm (NodeSource)
- Python 3 + pip + venv
- Tailscale resmi dari repo Debian

---

## 1. Buat Tailscale auth key

Buka Tailscale admin console:

**Settings → Keys → Generate auth key**

Saran:

- Aktifkan **Reusable** kalau container sering restart/deploy.
- Aktifkan **Pre-approved** kalau device approval dipakai di tailnet.
- Kalau pakai **Ephemeral**, node otomatis hilang dari tailnet saat container mati.
- Simpan key, formatnya `tskey-auth-...`.

---

## 2. Deploy ke Railway

1. Push folder ini ke repo GitHub.
2. Di Railway: **New Project → Deploy from GitHub repo**.
3. Railway otomatis mendeteksi `Dockerfile` (atau pakai `railway.json`).
4. Tambahkan environment variable:

   | Variable | Wajib | Keterangan |
   |---|---|---|
   | `TAILSCALE_KEY_AUTH` | ya | auth key Tailscale |
   | `SSH_PORT` | tidak | default `22` |
   | `TAILSCALE_HOSTNAME` | tidak | nama node di Tailscale |
   | `SSH_PASSWORD` | tidak | kalau diisi, password tidak random |
   | `SSH_AUTHORIZED_KEY` | tidak | public key tambahan untuk root |
   | `ENABLE_TAILSCALE_SSH` | tidak | `true` = pakai Tailscale SSH (ACL), bukan password |
   | `TAILSCALE_ACCEPT_DNS` | tidak | default `false` |
   | `TAILSCALE_EXTRA_ARGS` | tidak | argumen tambahan `tailscale up` |

5. **Disarankan**: tambahkan Railway Volume dan mount ke:

   ```
   /var/lib/tailscale
   ```

   Supaya identitas node Tailscale tidak berubah setiap deploy. Tanpa volume,
   node baru akan dibuat setiap container restart.

6. Deploy, lalu buka **Deploy Logs**. Cari banner:

   ```
   RAILWAY DEBIAN SSH - READY
     User       : root
     Password   : xxxxxxxxxxxxxxxxxxxx
     Tailscale  : 100.x.x.x
     Command    : ssh -p 22 root@100.x.x.x
   ```

---

## 3. SSH dari device yang ada di tailnet

Dari laptop/PC yang sudah login Tailscale:

```bash
ssh -p 22 root@100.x.x.x
```

Masukkan password random dari log Railway.

Kalau `SSH_PORT` diubah, pakai port yang sama saat SSH. Tailscale userspace
meneruskan port tersebut ke `localhost` di container.

---

## Catatan

- **Tidak perlu** expose port/domain publik di Railway. Akses hanya lewat IP Tailscale.
- Password random berubah setiap container restart. Kalau mau tetap, set `SSH_PASSWORD`.
- Password juga disimpan di `/root/.ssh_password` di dalam container.
- `ENABLE_TAILSCALE_SSH=true` mengaktifkan Tailscale SSH. Saat aktif, autentikasi
  SSH memakai ACL Tailscale, bukan password root. Untuk login password random,
  biarkan `false`.
- Outbound dari container bisa memakai SOCKS5/HTTP proxy Tailscale di
  `localhost:1055` kalau butuh keluar lewat tailnet:
  ```bash
  export ALL_PROXY=socks5://localhost:1055/
  ```
- Cek status Tailscale di dalam container:
  ```bash
  tailscale status
  tailscale ip -4
  ```
