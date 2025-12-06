#!/bin/bash
set -e  # 遇到错误立即退出

# 定义颜色
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

# 工作目录
WORK_DIR="/opt/docker-hub-proxy"

echo -e "${GREEN}==============================================${NC}"
echo -e "${GREEN}   Docker Hub 代理 (Caddy + Registry) 一键部署${NC}"
echo -e "${GREEN}==============================================${NC}"

# 1. 检查 Docker 环境
if ! command -v docker &> /dev/null; then
    echo -e "${RED}[错误] 未检测到 Docker，请先安装 Docker！${NC}"
    exit 1
fi

if ! docker compose version &> /dev/null && ! docker-compose version &> /dev/null; then
    echo -e "${RED}[错误] 未检测到 Docker Compose，请先安装！${NC}"
    exit 1
fi

# 2. 获取域名
echo -e "${YELLOW}请输入你的域名 (例如 hub.example.com):${NC}"
read -r -p "> " DOMAIN

if [ -z "$DOMAIN" ]; then
    echo -e "${RED}[错误] 域名不能为空！${NC}"
    exit 1
fi

# 检查域名格式
if ! [[ "$DOMAIN" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$ ]]; then
    echo -e "${RED}[错误] 域名格式不正确！${NC}"
    exit 1
fi

echo -e "${YELLOW}[提示] 请确保域名 $DOMAIN 已解析到本服务器 IP${NC}"
read -r -p "按回车键继续..."

# 3. 检查端口占用
if ss -tulpn | grep -q ':80\|:443'; then
    echo -e "${YELLOW}[警告] 端口 80 或 443 已被占用${NC}"
    ss -tulpn | grep ':80\|:443'
    read -r -p "是否继续？[y/n] > " CONTINUE
    if [[ ! "$CONTINUE" =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

# 4. 配置认证
echo -e "${YELLOW}是否开启密码保护 (防止他人盗用流量)? [y/n]${NC}"
read -r -p "> " ENABLE_AUTH

AUTH_CONFIG=""
USERNAME=""

if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
    echo -e "${YELLOW}请输入用户名:${NC}"
    read -r -p "> " USERNAME
    
    if [ -z "$USERNAME" ]; then
        echo -e "${RED}[错误] 用户名不能为空！${NC}"
        exit 1
    fi
    
    echo -e "${YELLOW}请输入密码:${NC}"
    read -r -s -p "> " PASSWORD
    echo ""
    
    if [ -z "$PASSWORD" ]; then
        echo -e "${RED}[错误] 密码不能为空！${NC}"
        exit 1
    fi
    
    echo -e "${GREEN}[信息] 正在拉取 Caddy 镜像以生成密码哈希...${NC}"
    if ! docker pull caddy:latest > /dev/null 2>&1; then
        echo -e "${RED}[错误] 拉取 Caddy 镜像失败！${NC}"
        exit 1
    fi
    
    # 生成哈希
    HASHED_PASSWORD=$(docker run --rm caddy caddy hash-password --plaintext "$PASSWORD")
    
    if [ -z "$HASHED_PASSWORD" ]; then
        echo -e "${RED}[错误] 密码哈希生成失败！${NC}"
        exit 1
    fi
    
    # 构建 auth 配置 (注意缩进)
    AUTH_CONFIG="    basic_auth {
        $USERNAME \$2a$(echo "$HASHED_PASSWORD" | sed 's/\$/\\$/g' | cut -d'$' -f3-)
    }"
fi

# 5. 创建目录
echo -e "${GREEN}[信息] 创建工作目录: $WORK_DIR${NC}"
mkdir -p "$WORK_DIR/data"
cd "$WORK_DIR" || exit 1

# 6. 生成 docker-compose.yml
cat > docker-compose.yml <<EOF
version: '3.8'

services:
  # Docker Hub 代理
  registry-dockerhub:
    image: registry:2
    restart: always
    container_name: registry-dockerhub
    environment:
      REGISTRY_PROXY_REMOTEURL: https://registry-1.docker.io
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
    volumes:
      - ./data/registry-dockerhub:/var/lib/registry
    networks:
      - proxy-net

  # GitHub Container Registry 代理
  registry-ghcr:
    image: registry:2
    restart: always
    container_name: registry-ghcr
    environment:
      REGISTRY_PROXY_REMOTEURL: https://ghcr.io
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
    volumes:
      - ./data/registry-ghcr:/var/lib/registry
    networks:
      - proxy-net

  caddy:
    image: caddy:latest
    restart: always
    container_name: caddy-proxy
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"  # 支持 HTTP/3
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./data/caddy_data:/data
      - ./data/caddy_config:/config
    depends_on:
      - registry-dockerhub
      - registry-ghcr
    networks:
      - proxy-net

networks:
  proxy-net:
    driver: bridge
EOF

# 7. 生成 Caddyfile
cat > Caddyfile <<EOF
# Docker Hub 代理
hub.$DOMAIN {
    reverse_proxy registry-dockerhub:5000
    
    # 认证配置
$AUTH_CONFIG

    # 安全头部
    header {
        -Server
        Strict-Transport-Security "max-age=31536000;"
    }
    
    # 日志
    log {
        output file /data/access-dockerhub.log
        format json
    }
}

# GitHub Container Registry 代理
ghcr.$DOMAIN {
    reverse_proxy registry-ghcr:5000
    
    # 认证配置
$AUTH_CONFIG

    # 安全头部
    header {
        -Server
        Strict-Transport-Security "max-age=31536000;"
    }
    
    # 日志
    log {
        output file /data/access-ghcr.log
        format json
    }
}
EOF

# 8. 预检查配置文件
echo -e "${GREEN}[信息] 检查配置文件...${NC}"
echo -e "${YELLOW}--- Caddyfile 内容 ---${NC}"
cat Caddyfile
echo -e "${YELLOW}----------------------${NC}"

read -r -p "配置是否正确？[y/n] > " CONFIRM
if [[ ! "$CONFIRM" =~ ^[Yy]$ ]]; then
    echo -e "${YELLOW}[取消] 已取消部署${NC}"
    exit 0
fi

# 9. 停止旧容器 (如果存在)
echo -e "${GREEN}[信息] 清理旧容器...${NC}"
if docker compose version &> /dev/null; then
    docker compose down 2>/dev/null || true
else
    docker-compose down 2>/dev/null || true
fi

# 10. 启动服务
echo -e "${GREEN}[信息] 正在启动服务...${NC}"
if docker compose version &> /dev/null; then
    docker compose up -d
else
    docker-compose up -d
fi

# 11. 等待服务启动
echo -e "${GREEN}[信息] 等待服务启动...${NC}"
sleep 5

# 12. 检查服务状态
if docker compose version &> /dev/null; then
    docker compose ps
else
    docker-compose ps
fi

# 13. 输出使用说明
echo -e "${GREEN}==============================================${NC}"
echo -e "${GREEN}   部署成功！   ${NC}"
echo -e "${GREEN}==============================================${NC}"
echo -e ""
echo -e "${YELLOW}重要提示：${NC}"
echo -e "1. 请确保域名 ${GREEN}$DOMAIN${NC} 已正确解析到本服务器"
echo -e "2. Caddy 会自动申请 Let's Encrypt SSL 证书"
echo -e "3. 首次访问可能需要等待 1-2 分钟完成证书申请"
echo -e ""

if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
    echo -e "${YELLOW}使用方法（需认证）：${NC}"
    echo -e "1. 登录代理服务器："
    echo -e "   ${GREEN}docker login $DOMAIN${NC}"
    echo -e "   用户名: ${GREEN}$USERNAME${NC}"
    echo -e ""
    echo -e "2. 拉取镜像："
    echo -e "   ${GREEN}docker pull $DOMAIN/library/alpine:latest${NC}"
    echo -e "   ${GREEN}docker pull $DOMAIN/mysql/mysql-server:latest${NC}"
else
    echo -e "${YELLOW}使用方法（无认证）：${NC}"
    echo -e "   ${GREEN}docker pull $DOMAIN/library/alpine:latest${NC}"
    echo -e "   ${GREEN}docker pull $DOMAIN/mysql/mysql-server:latest${NC}"
fi

echo -e ""
echo -e "${YELLOW}管理命令：${NC}"
echo -e "查看日志: ${GREEN}cd $WORK_DIR && docker compose logs -f${NC}"
echo -e "停止服务: ${GREEN}cd $WORK_DIR && docker compose down${NC}"
echo -e "重启服务: ${GREEN}cd $WORK_DIR && docker compose restart${NC}"
echo -e ""
echo -e "配置文件路径: ${GREEN}$WORK_DIR${NC}"