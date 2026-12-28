# Sprout Docker 部署

生产只使用 PostgreSQL。`server/sprout.sqlite*` 是本地遗留文件，不参与构建、镜像或部署；本流程不提供 SQLite 到 PostgreSQL 的迁移。

## 首次准备

在 Linux 主机安装 Docker Engine 和 Docker Compose plugin，创建部署目录：

```sh
sudo mkdir -p /opt/sprout
sudo chown "$USER" /opt/sprout
cp deploy/compose.yml deploy/Caddyfile deploy/deploy.sh /opt/sprout/
cp deploy/.env.example /opt/sprout/.env
chmod 600 /opt/sprout/.env
```

编辑 `/opt/sprout/.env`，填写真实值。不要提交这个文件：

```env
IMAGE_REPOSITORY=ghcr.io/OWNER/REPOSITORY/sprout-sync
SPROUT_VERSION=v0.0.0
CADDY_IMAGE=caddy:2.10.2-alpine
DATABASE_URL=postgresql://USER:PASSWORD@POSTGRES_HOST:5432/DATABASE
```

如果 GHCR 包是私有的，在主机上登录一次：

```sh
echo '<read-packages-token>' | docker login ghcr.io --username '<github-user>' --password-stdin
```

不要把 token 写进脚本、Compose 文件或仓库。

## 公网 IP 访问

当前 `Caddyfile` 监听 HTTP 80 端口，应用只在 Docker 内网监听 8787：

```text
http://<公网IP>/
```

云安全组和主机防火墙只需放行 TCP 80。不要把 8787 暴露到公网。

容器内的 `SPROUT_HOST=0.0.0.0` 是必要配置；否则 Caddy 无法访问应用。

没有域名时不启用 HTTPS。HTTP 会明文传输密码、session token 和家庭记录，只适合 staging 或临时验收。申请域名后，把 `Caddyfile` 的 `:80` 改为域名并同时开放 443，让 Caddy 管理 TLS。

## 手工部署与回滚

部署脚本通过传入版本号执行：

```sh
SPROUT_VERSION=v1.2.3 ./deploy.sh
```

脚本会拉取指定镜像、启动服务、等待容器健康检查通过，再写入 `.env` 的 `SPROUT_VERSION`。健康检查失败时会恢复部署前的版本；第一次部署没有旧版本时不会伪造回滚。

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
- `PROD_DEPLOY_PATH`：部署目录，通常为 `/opt/sprout`。

生产主机的 `/opt/sprout/.env` 由管理员维护，至少包含 `DATABASE_URL` 和 `IMAGE_REPOSITORY`。GitHub Actions 不读取、不上传、不打印数据库连接串。

推送 `v*` tag 后，Actions 会通过 GHCR 发布镜像并 SSH 部署对应的 Git SHA tag。镜像同时带 release tag；生产 Compose 不使用可变的 `latest`。
