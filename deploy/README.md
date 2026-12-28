# Sprout Docker 部署

生产只使用 PostgreSQL。`server/sprout.sqlite*` 是本地遗留文件，不参与构建、镜像或部署；本流程不提供 SQLite 到 PostgreSQL 的迁移。

## 首次准备

在 Linux 主机安装 Docker Engine 和 Docker Compose plugin，创建部署目录：

```sh
sudo mkdir -p /opt/sprout
sudo chown "$USER" /opt/sprout
test -e /opt/sprout/.env || install -m 600 deploy/.env.example /opt/sprout/.env
```

编辑 `/opt/sprout/.env`，填写真实值。不要提交这个文件：

```env
IMAGE_REPOSITORY=ghcr.io/OWNER/sprout
SITE_ADDRESS=sync.example.com
CADDY_IMAGE=caddy:2.10.2-alpine
POSTGRES_USER=sprout
POSTGRES_PASSWORD=REPLACE_WITH_DATABASE_PASSWORD
POSTGRES_DB=sprout
DATABASE_URL=postgresql://sprout:REPLACE_WITH_URL_ENCODED_PASSWORD@postgres:5432/sprout
```

`postgres` 是本项目独立的数据服务，数据保存在 `postgres_data` 卷。它只在内部网络监听 5432，不发布宿主机端口。首次启动空数据卷时，镜像会创建对应的用户和数据库。密码改动不会更新已有数据卷中的用户；使用新密码需通过 `psql` 修改角色，并更新 `.env`。`DATABASE_URL` 必须使用百分号编码后的密码，`POSTGRES_PASSWORD` 保持原始密码。首次部署先创建 `postgres` 再启动 `sprout`；后续应用部署和回滚不会重建已有数据库。

## 公网 HTTPS

`SITE_ADDRESS` 只填域名，不加协议、端口或路径。将域名的 `A` 记录指向主机公网 IPv4；仅在 IPv6 可达时配置 `AAAA`。云安全组和主机防火墙需允许 TCP 80、443，并确保它们不被其他服务占用。Caddy 自动申请 TLS 证书并将 HTTP 重定向到 HTTPS；应用端口 8787 不对外发布。

发版后从外网运行 `curl --fail --show-error https://sync.example.com/health`，确认返回 `{"status":"ok"}`。App 的「服务器地址」填 `https://sync.example.com`，不带 `/health`。

## 手工部署与回滚

若还没通过 Actions 上传部署文件，先将 `deploy/compose.yml`、`deploy/Caddyfile` 和 `deploy/deploy.sh` 复制到 `/opt/sprout/`。进入该目录后，传入已发布的版本：

```sh
cd /opt/sprout
SPROUT_VERSION=v1.2.3 sh ./deploy.sh
```

脚本会拉取指定镜像并等待应用健康，再将版本写入 `.env`，最后启动 Caddy。应用启动或健康检查失败时只恢复上一版应用，并等待它恢复健康；首次部署没有旧版本可回滚。Caddy 启动失败会使发布失败，但不回滚已健康的应用。TLS 证书是否签发成功以外网 HTTPS 验收为准。

容器健康检查实际请求：

```text
GET http://127.0.0.1:8787/health
```

该接口执行 PostgreSQL `SELECT 1`，数据库不可用时返回 503。

## GitHub Actions secrets

`release.yml` 需要配置：

- `PROD_HOST`：Linux 主机公网 IP 或主机名；
- `PROD_USER`：SSH 用户；
- `PROD_SSH_PRIVATE_KEY`：部署用私钥；
- `PROD_KNOWN_HOSTS`：`ssh-keyscan` 生成的主机公钥；
- `PROD_DEPLOY_PATH`：不含空格的绝对路径，通常为 `/opt/sprout`。

生产主机的 `/opt/sprout/.env` 由管理员维护，至少包含 `POSTGRES_USER`、`POSTGRES_PASSWORD`、`POSTGRES_DB`、`DATABASE_URL`、`IMAGE_REPOSITORY` 和 `SITE_ADDRESS`。GitHub Actions 上传 Compose、Caddyfile 和部署脚本，不读取或上传 `.env`。

首次发版前，先把 `Release` workflow 合入默认分支。如果镜像包还不存在，在 Actions 手动运行一次 `Release`：它只发布 Git SHA 镜像，不连云主机。包创建后，在 GHCR 的 Package settings 将可见性改为 Public。云主机匿名拉取公开镜像，无需 GHCR 登录；推送镜像仍由 Actions 使用 `GITHUB_TOKEN`。

确认包已公开后，推送 `v*` tag。Actions 发布 release tag 和 Git SHA tag，再通过 SSH 部署完整 SHA。生产 Compose 不使用 `latest`。

如果已用旧镜像仓库部署，将 `.env` 的 `IMAGE_REPOSITORY` 改为新地址；首发前先把当前运行的 SHA tag 复制到新镜像仓库，确保可回滚。
