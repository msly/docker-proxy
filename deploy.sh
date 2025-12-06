#!/bin/bash

# 定义颜色
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 工作目录
WORK_DIR="/opt/docker-hub-proxy"

echo -e "${GREEN}==============================================${NC}"
echo -e "${GREEN}   Docker Hub 代理 (Caddy + Registry) 一键部署脚本${NC}"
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

# 2. 获取用户输入
echo -e "${YELLOW}请输入你的域名 (例如 hub.example.com):${NC}"
read -p "> " DOMAIN

if [ -z "$DOMAIN" ]; then
    echo -e "${RED}[错误] 域名不能为空！${NC}"
    exit 1
fi

echo -e "${YELLOW}是否开启密码保护 (防止他人盗用流量)? [y/n]${NC}"
read -p "> " ENABLE_AUTH

AUTH_CONFIG=""
if [[ "$ENABLE_AUTH" == "y" || "$ENABLE_AUTH" == "Y" ]]; then
    echo -e "${YELLOW}请输入用户名:${NC}"
    read -p "> " USERNAME
    echo -e "${YELLOW}请输入密码:${NC}"
    read -s -p "> " PASSWORD
    echo ""
    
    echo -e "${GREEN}[信息] 正在拉取 Caddy 镜像以生成密码哈希...${NC}"
    docker pull caddy:latest > /dev/null 2>&1
    
    # 生成哈希
    HASHED_PASSWORD=$(docker run --rm caddy caddy hash-password --plaintext "$PASSWORD")
    
    if [ -z "$HASHED_PASSWORD" ]; then
        echo -e "${RED}[错误] 密码哈希生成失败！${NC}"
        exit 1
    fi

    # 构建 Caddyfile 的 auth 部分
    AUTH_CONFIG="basic_auth {
        $USERNAME $HASHED_PASSWORD
    }"
fi

# 3. 创建目录和文件
echo -e "${GREEN}[信息] 创建工作目录: $WORK_DIR${NC}"
mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

# 4. 生成 docker-compose.yml
cat > docker-compose.yml <<EOF
version: '3.8'

services:
  registry:
    image: registry:2
    restart: always
    container_name: registry-mirror
    environment:
      REGISTRY_PROXY_REMOTEURL: https://registry-1.docker.io
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
    volumes:
      - ./data/registry:/var/lib/registry

  caddy:
    image: caddy:latest
    restart: always
    container_name: caddy-proxy
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile
      - ./data/caddy_data:/data
      - ./data/caddy_config:/config
    depends_on:
      - registry
EOF

# 5. 生成 Caddyfile
cat > Caddyfile <<EOF
$DOMAIN {
    reverse_proxy registry:5000

    $AUTH_CONFIG
    
    # 增加一些头部处理以提高兼容性
    header {
        -Server
    }
}
EOF

# 6. 启动服务
echo -e "${GREEN}[信息] 正在启动服务...${NC}"

# 兼容新旧版本 compose 命令
if docker compose version &> /dev/null; then
    docker compose up -d
else
    docker-compose up -d
fi

if [ $? -eq 0 ]; then
    echo -e "${GREEN}==============================================${NC}"
    echo -e "${GREEN}   部署成功！   ${NC}"
    echo -e "${GREEN}==============================================${NC}"
    echo -e "使用方法："
    if [[ "$ENABLE_AUTH" == "y" || "$ENABLE_AUTH" == "Y" ]]; then
        echo -e "1. 登录 (只需一次):"
        echo -e "   docker login $DOMAIN"
        echo -e "   (输入用户名: $USERNAME 和你的密码)"
    fi
    echo -e "2. 拉取镜像:"
    echo -e "   docker pull $DOMAIN/library/alpine:latest"
    echo -e "   docker pull $DOMAIN/mysql/mysql-server:latest"
    echo -e ""
    echo -e "配置文件路径: $WORK_DIR"
    echo -e "查看日志: cd $WORK_DIR && docker compose logs -f"
else
    echo -e "${RED}[错误] 部署失败，请检查上方报错信息。${NC}"
    echo -e "常见原因：端口 80/443 被占用，或 Docker 服务异常。"
fi