# ProDesk account server

1. Copy this folder to the server (for example `/opt/prodesk-api`).
2. Open TCP port 21114 in the Oracle Cloud security list and in the server firewall.
3. Run `docker compose up -d` in the folder.
4. Open `http://desk.protechtor.app:21114/_admin/` and sign in as `admin`.
   The first admin password is printed in `docker logs prodesk-api`. Change it right away.
5. In ProDesk: Settings -> Network -> API server -> `http://desk.protechtor.app:21114`.
