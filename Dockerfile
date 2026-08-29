# syntax=docker/dockerfile:1

# DeepSeek Harness (dsh) — 构建源码并运行 dsh web（默认端口 3080）
#
# 构建（在仓库根目录）:
#   docker build -t dsh-web ./deepseek-harness
# 或:
#   docker compose build
#
# 运行:
#   docker compose up -d        # http://localhost:3080

# 官方 Node.js 22 镜像（Debian bookworm-slim，满足 engines: ^22.19.0）
FROM node:22-bookworm-slim

# 原生依赖（node-pty / koffi）需要编译工具链；tzdata 提供容器内时区
# apt 与 npm 均走国内镜像加速（中国大陆网络下直连 deb.debian.org / registry.npmjs.org 很慢）
RUN sed -i 's|deb.debian.org|mirrors.aliyun.com|g' /etc/apt/sources.list.d/debian.sources \
    && apt-get update && apt-get install -y --no-install-recommends \
    python3 make g++ tzdata \
    && rm -rf /var/lib/apt/lists/*

# 固定 pnpm 版本，与仓库 package.json 的 packageManager 字段一致（pnpm@11.7.0）
# COREPACK_NPM_REGISTRY 用于 corepack 下载 pnpm 本体；.npmrc 供 pnpm 解析依赖时使用
ENV PNPM_HOME=/pnpm \
    PATH=/pnpm:$PATH \
    COREPACK_ENABLE_DOWNLOAD_PROMPT=0 \
    COREPACK_NPM_REGISTRY=https://registry.npmmirror.com \
    TZ=Asia/Shanghai
RUN corepack enable && corepack prepare pnpm@11.7.0 --activate \
    && printf 'registry=https://registry.npmmirror.com\n' > /root/.npmrc

# 设置工作目录
WORKDIR /app

# 先只复制依赖清单与所有 workspace 目录，最大化层缓存
# （pnpm-workspace.yaml 列出的 vendor/packages/apps/native/python/website 缺一不可）
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY patches ./patches
COPY scripts ./scripts
COPY vendor ./vendor
COPY packages ./packages
COPY apps ./apps
COPY native ./native
COPY python ./python
COPY website ./website

# 锁定安装；pnpm-workspace.yaml 的 allowBuilds 白名单已放行 node-pty 等原生构建
RUN pnpm install --frozen-lockfile

# 复制其余源码并执行完整构建（build:lib + build:web）
# 镜像内没有 .git，通过 DSH_CLIENT_COMMIT_HASH 提供显式提交哈希以满足构建元数据
# （scripts/build.ts 无该变量时会执行 git rev-parse HEAD 而失败）
COPY . .
RUN DSH_CLIENT_COMMIT_HASH=0000000 pnpm run build

# dsh web 默认监听 3080
EXPOSE 3080

# 容器部署覆盖层：把 webserver 的 host 显式设为 0.0.0.0。
# 命令行护栏拒绝字面量 --host 0.0.0.0（防暴露 RCE），显式配置层是
# 留给受控部署的路径；宿主机端口映射仍应默认只绑定回环。
CMD ["pnpm", "dsh", "web", "--patch", "/app/docker-web.cordis.patch.yml"]
