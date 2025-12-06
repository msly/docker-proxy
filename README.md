# Docker Hub Mirror Proxy (Caddy + Registry)

这是一个基于 **Caddy** (用于自动 HTTPS/反向代理) 和 **Docker Registry** (用于缓存/镜像存储) 的轻量级 Docker Hub 镜像加速/反代方案。

**主要特点：**
*   🚀 **无需客户端配置**：客户端直接 `docker pull`，无需修改 `daemon.json` 或重启 Docker 服务。
*   🔒 **自动 HTTPS**：Caddy 自动申请并续期 Let's Encrypt 证书。
*   ⚡ **本地缓存**：拉取过的镜像会缓存到服务器，第二次拉取速度极快。
*   🛡️ **安全认证**：支持 Basic Auth（账号密码），防止公共滥用。
*   🐳 **一键部署**：提供自动化 Shell 脚本，秒级部署。

---

## 📋 前置要求

1.  一台 Linux 服务器 (VPS)，已安装 Docker 和 Docker Compose。
2.  一个域名 (例如 `hub.example.com`)。
3.  **关键**：将域名 A 记录解析到服务器 IP。
4.  服务器的 **80** 和 **443** 端口未被占用且防火墙已放行。

---

## 🛠️ 快速部署

我们提供了一个一键部署脚本，它会自动检测环境、生成配置文件并启动服务。

1. **下载或创建部署脚本**
   
   将以下内容保存为 `deploy.sh`，或直接复制你的脚本文件到服务器：

   ```bash
   # 赋予执行权限
   chmod +x deploy.sh