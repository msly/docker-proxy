#!/bin/bash
set -e  # 遇到错误立即退出

# 定义颜色
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# 工作目录
WORK_DIR="/opt/docker-registry-proxy"

echo -e "${GREEN}==============================================${NC}"
echo -e "${GREEN}   多源容器镜像代理一键部署脚本${NC}"
echo -e "${GREEN}   支持: Docker Hub, GitHub, GCR, K8s, Quay, NVIDIA${NC}"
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

# 2. 获取基础域名
echo -e "${YELLOW}请输入你的基础域名 (例如 registry.example.com):${NC}"
echo -e "${BLUE}提示: 将自动创建子域名如 hub.registry.example.com${NC}"
read -r -p "> " BASE_DOMAIN

if [ -z "$BASE_DOMAIN" ]; then
    echo -e "${RED}[错误] 域名不能为空！${NC}"
    exit 1
fi

# 检查域名格式
if ! [[ "$BASE_DOMAIN" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$ ]]; then
    echo -e "${RED}[错误] 域名格式不正确！${NC}"
    exit 1
fi

echo ""
echo -e "${YELLOW}需要配置以下 DNS 解析记录 (A 记录指向本服务器):${NC}"
echo -e "  hub.$BASE_DOMAIN      → Docker Hub"
echo -e "  ghcr.$BASE_DOMAIN     → GitHub Container Registry"
echo -e "  gcr.$BASE_DOMAIN      → Google Container Registry"
echo -e "  k8s.$BASE_DOMAIN      → Kubernetes Registry"
echo -e "  quay.$BASE_DOMAIN     → Quay.io"
echo -e "  nvcr.$BASE_DOMAIN     → NVIDIA GPU Cloud"
echo ""
read -r -p "DNS 已配置完成？按回车继续..."

# 3. 检查端口占用
if ss -tulpn | grep -q ':80\|:443'; then
    echo -e "${YELLOW}[警告] 端口 80 或 443 已被占用${NC}"
    ss -tulpn | grep ':80\|:443'
    read -r -p "是否继续？[y/n] > " CONTINUE
    if [[ ! "$CONTINUE" =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

# 4. 选择要启用的镜像源
echo ""
echo -e "${YELLOW}选择要启用的镜像源 (默认全部启用):${NC}"
echo -e "1. Docker Hub       (hub.$BASE_DOMAIN)"
echo -e "2. GitHub           (ghcr.$BASE_DOMAIN)"
echo -e "3. Google GCR       (gcr.$BASE_DOMAIN)"
echo -e "4. Kubernetes       (k8s.$BASE_DOMAIN)"
echo -e "5. Quay.io          (quay.$BASE_DOMAIN)"
echo -e "6. NVIDIA           (nvcr.$BASE_DOMAIN)"
echo ""
read -r -p "输入要启用的编号 (用空格分隔, 直接回车=全部): " SELECTED

# 默认全部启用
if [ -z "$SELECTED" ]; then
    ENABLE_DOCKERHUB=true
    ENABLE_GHCR=true
    ENABLE_GCR=true
    ENABLE_K8S=true
    ENABLE_QUAY=true
    ENABLE_NVCR=true
else
    ENABLE_DOCKERHUB=false
    ENABLE_GHCR=false
    ENABLE_GCR=false
    ENABLE_K8S=false
    ENABLE_QUAY=false
    ENABLE_NVCR=false
    
    for num in $SELECTED; do
        case $num in
            1) ENABLE_DOCKERHUB=true ;;
            2) ENABLE_GHCR=true ;;
            3) ENABLE_GCR=true ;;
            4) ENABLE_K8S=true ;;
            5) ENABLE_QUAY=true ;;
            6) ENABLE_NVCR=true ;;
        esac
    done
fi

# 5. 配置认证
echo ""
echo -e "${YELLOW}是否启用全局密码保护？[y/n]${NC}"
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
    
    echo -e "${GREEN}[信息] 生成密码哈希...${NC}"
    docker pull caddy:latest > /dev/null 2>&1
    HASHED_PASSWORD=$(docker run --rm caddy caddy hash-password --plaintext "$PASSWORD")
    
    if [ -z "$HASHED_PASSWORD" ]; then
        echo -e "${RED}[错误] 密码哈希生成失败！${NC}"
        exit 1
    fi
    
    AUTH_CONFIG="    basic_auth {
        $USERNAME $HASHED_PASSWORD
    }"
fi

# 6. 创建目录
echo -e "${GREEN}[信息] 创建工作目录: $WORK_DIR${NC}"
mkdir -p "$WORK_DIR/data"
cd "$WORK_DIR" || exit 1

# 7. 生成 docker-compose.yml
echo -e "${GREEN}[信息] 生成 docker-compose.yml...${NC}"

cat > docker-compose.yml <<'EOF_COMPOSE'
version: '3.8'

services:
EOF_COMPOSE

# 添加 Docker Hub
if [ "$ENABLE_DOCKERHUB" = true ]; then
    cat >> docker-compose.yml <<'EOF_DOCKERHUB'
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

EOF_DOCKERHUB
fi

# 添加 GitHub
if [ "$ENABLE_GHCR" = true ]; then
    cat >> docker-compose.yml <<'EOF_GHCR'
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

EOF_GHCR
fi

# 添加 GCR
if [ "$ENABLE_GCR" = true ]; then
    cat >> docker-compose.yml <<'EOF_GCR'
  registry-gcr:
    image: registry:2
    restart: always
    container_name: registry-gcr
    environment:
      REGISTRY_PROXY_REMOTEURL: https://gcr.io
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
    volumes:
      - ./data/registry-gcr:/var/lib/registry
    networks:
      - proxy-net

EOF_GCR
fi

# 添加 Kubernetes
if [ "$ENABLE_K8S" = true ]; then
    cat >> docker-compose.yml <<'EOF_K8S'
  registry-k8s:
    image: registry:2
    restart: always
    container_name: registry-k8s
    environment:
      REGISTRY_PROXY_REMOTEURL: https://registry.k8s.io
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
    volumes:
      - ./data/registry-k8s:/var/lib/registry
    networks:
      - proxy-net

EOF_K8S
fi

# 添加 Quay
if [ "$ENABLE_QUAY" = true ]; then
    cat >> docker-compose.yml <<'EOF_QUAY'
  registry-quay:
    image: registry:2
    restart: always
    container_name: registry-quay
    environment:
      REGISTRY_PROXY_REMOTEURL: https://quay.io
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
    volumes:
      - ./data/registry-quay:/var/lib/registry
    networks:
      - proxy-net

EOF_QUAY
fi

# 添加 NVIDIA
if [ "$ENABLE_NVCR" = true ]; then
    cat >> docker-compose.yml <<'EOF_NVCR'
  registry-nvcr:
    image: registry:2
    restart: always
    container_name: registry-nvcr
    environment:
      REGISTRY_PROXY_REMOTEURL: https://nvcr.io
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
    volumes:
      - ./data/registry-nvcr:/var/lib/registry
    networks:
      - proxy-net

EOF_NVCR
fi

# 添加 Caddy
cat >> docker-compose.yml <<'EOF_CADDY'
  caddy:
    image: caddy:latest
    restart: always
    container_name: caddy-proxy
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./data/caddy_data:/data
      - ./data/caddy_config:/config
    networks:
      - proxy-net

networks:
  proxy-net:
    driver: bridge
EOF_CADDY

# 8. 生成 Caddyfile
echo -e "${GREEN}[信息] 生成 Caddyfile...${NC}"

cat > Caddyfile <<EOF
# 通用配置
{
    admin off
    log {
        output file /data/caddy.log
        format json
    }
}

EOF

# Docker Hub
if [ "$ENABLE_DOCKERHUB" = true ]; then
    cat >> Caddyfile <<EOF
# Docker Hub 代理
hub.$BASE_DOMAIN {
    reverse_proxy registry-dockerhub:5000
    
$AUTH_CONFIG

    header {
        -Server
        Strict-Transport-Security "max-age=31536000;"
    }
}

EOF
fi

# GitHub
if [ "$ENABLE_GHCR" = true ]; then
    cat >> Caddyfile <<EOF
# GitHub Container Registry 代理
ghcr.$BASE_DOMAIN {
    reverse_proxy registry-ghcr:5000
    
$AUTH_CONFIG

    header {
        -Server
        Strict-Transport-Security "max-age=31536000;"
    }
}

EOF
fi

# GCR
if [ "$ENABLE_GCR" = true ]; then
    cat >> Caddyfile <<EOF
# Google Container Registry 代理
gcr.$BASE_DOMAIN {
    reverse_proxy registry-gcr:5000
    
$AUTH_CONFIG

    header {
        -Server
        Strict-Transport-Security "max-age=31536000;"
    }
}

EOF
fi

# Kubernetes
if [ "$ENABLE_K8S" = true ]; then
    cat >> Caddyfile <<EOF
# Kubernetes Registry 代理
k8s.$BASE_DOMAIN {
    reverse_proxy registry-k8s:5000
    
$AUTH_CONFIG

    header {
        -Server
        Strict-Transport-Security "max-age=31536000;"
    }
}

EOF
fi

# Quay
if [ "$ENABLE_QUAY" = true ]; then
    cat >> Caddyfile <<EOF
# Quay.io 代理
quay.$BASE_DOMAIN {
    reverse_proxy registry-quay:5000
    
$AUTH_CONFIG

    header {
        -Server
        Strict-Transport-Security "max-age=31536000;"
    }
}

EOF
fi

# NVIDIA
if [ "$ENABLE_NVCR" = true ]; then
    cat >> Caddyfile <<EOF
# NVIDIA GPU Cloud 代理
nvcr.$BASE_DOMAIN {
    reverse_proxy registry-nvcr:5000
    
$AUTH_CONFIG

    header {
        -Server
        Strict-Transport-Security "max-age=31536000;"
    }
}

EOF
fi

# 9. 预览配置
echo -e "${GREEN}[信息] 配置文件预览${NC}"
echo -e "${YELLOW}--- docker-compose.yml ---${NC}"
cat docker-compose.yml
echo ""
echo -e "${YELLOW}--- Caddyfile ---${NC}"
cat Caddyfile
echo -e "${YELLOW}-------------------------${NC}"
echo ""

read -r -p "配置正确？按回车开始部署 (Ctrl+C 取消)..."

# 10. 清理旧容器
echo -e "${GREEN}[信息] 清理旧容器...${NC}"
if docker compose version &> /dev/null; then
    docker compose down 2>/dev/null || true
else
    docker-compose down 2>/dev/null || true
fi

# 11. 启动服务
echo -e "${GREEN}[信息] 启动服务...${NC}"
if docker compose version &> /dev/null; then
    docker compose up -d
else
    docker-compose up -d
fi

# 12. 等待服务启动
echo -e "${GREEN}[信息] 等待服务启动 (10秒)...${NC}"
sleep 10

# 13. 检查服务状态
if docker compose version &> /dev/null; then
    docker compose ps
else
    docker-compose ps
fi

# 14. 输出使用说明
echo ""
echo -e "${GREEN}==============================================${NC}"
echo -e "${GREEN}   部署成功！   ${NC}"
echo -e "${GREEN}==============================================${NC}"
echo ""

if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
    echo -e "${YELLOW}认证信息：${NC}"
    echo -e "  用户名: ${GREEN}$USERNAME${NC}"
    echo -e "  密码: ${GREEN}(你设置的密码)${NC}"
    echo ""
fi

echo -e "${YELLOW}使用示例：${NC}"
echo ""

if [ "$ENABLE_DOCKERHUB" = true ]; then
    echo -e "${BLUE}Docker Hub (hub.$BASE_DOMAIN):${NC}"
    if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
        echo -e "  docker login hub.$BASE_DOMAIN"
    fi
    echo -e "  docker pull hub.$BASE_DOMAIN/library/alpine:latest"
    echo -e "  docker pull hub.$BASE_DOMAIN/library/nginx:latest"
    echo -e "  docker pull hub.$BASE_DOMAIN/mysql/mysql-server:latest"
    echo ""
fi

if [ "$ENABLE_GHCR" = true ]; then
    echo -e "${BLUE}GitHub (ghcr.$BASE_DOMAIN):${NC}"
    if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
        echo -e "  docker login ghcr.$BASE_DOMAIN"
    fi
    echo -e "  docker pull ghcr.$BASE_DOMAIN/owner/repo:tag"
    echo ""
fi

if [ "$ENABLE_GCR" = true ]; then
    echo -e "${BLUE}Google GCR (gcr.$BASE_DOMAIN):${NC}"
    if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
        echo -e "  docker login gcr.$BASE_DOMAIN"
    fi
    echo -e "  docker pull gcr.$BASE_DOMAIN/google-containers/pause:3.2"
    echo ""
fi

if [ "$ENABLE_K8S" = true ]; then
    echo -e "${BLUE}Kubernetes (k8s.$BASE_DOMAIN):${NC}"
    if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
        echo -e "  docker login k8s.$BASE_DOMAIN"
    fi
    echo -e "  docker pull k8s.$BASE_DOMAIN/pause:3.9"
    echo -e "  docker pull k8s.$BASE_DOMAIN/kube-apiserver:v1.28.0"
    echo ""
fi

if [ "$ENABLE_QUAY" = true ]; then
    echo -e "${BLUE}Quay.io (quay.$BASE_DOMAIN):${NC}"
    if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
        echo -e "  docker login quay.$BASE_DOMAIN"
    fi
    echo -e "  docker pull quay.$BASE_DOMAIN/coreos/etcd:latest"
    echo ""
fi

if [ "$ENABLE_NVCR" = true ]; then
    echo -e "${BLUE}NVIDIA (nvcr.$BASE_DOMAIN):${NC}"
    if [[ "$ENABLE_AUTH" =~ ^[Yy]$ ]]; then
        echo -e "  docker login nvcr.$BASE_DOMAIN"
    fi
    echo -e "  docker pull nvcr.$BASE_DOMAIN/nvidia/cuda:12.0-base"
    echo ""
fi

echo -e "${YELLOW}管理命令：${NC}"
echo -e "  查看日志: ${GREEN}cd $WORK_DIR && docker compose logs -f${NC}"
echo -e "  停止服务: ${GREEN}cd $WORK_DIR && docker compose down${NC}"
echo -e "  重启服务: ${GREEN}cd $WORK_DIR && docker compose restart${NC}"
echo -e "  查看状态: ${GREEN}cd $WORK_DIR && docker compose ps${NC}"
echo ""
echo -e "配置文件: ${GREEN}$WORK_DIR${NC}"
echo -e "证书自动续期: ${GREEN}Caddy 会自动管理 SSL 证书${NC}"
echo ""
echo -e "${YELLOW}注意事项：${NC}"
echo -e "1. 首次访问可能需要 1-2 分钟等待 SSL 证书申请"
echo -e "2. 确保所有子域名 DNS 已正确解析"
echo -e "3. 镜像会缓存在 $WORK_DIR/data/ 目录下"