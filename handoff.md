# ToConnect-Server 交接文档（Handoff）

> 本文件用于记录本仓库相对上游的定制改动、构建发布方式与后续迭代方法。
> 每次跟随上游升级或改动本仓库后，请同步更新本文档。

---

## 1. 这个仓库是什么

- 上游项目：**RemLink** —— 基于 AnyConnect/OpenConnect 协议的 VPN 服务端（Go + Vue）。
- 本仓库是上游的 **Fork**，用于 **ToConnect 客户端** 的联调与测试，并额外发布可下载的二进制到 Release。
- 协议：AGPL-3.0（沿用上游 LICENSE，二次分发需遵守）。

| 项 | 值 |
| --- | --- |
| 上游仓库 | https://github.com/wsczx/RemLink |
| 本仓库 | https://github.com/yydylab/ToConnect-Server |
| 上游基线分支 | `dev` |
| 上游基线 commit | `3721b64a06181d64f746ad2c6307dd29b2053479` |
| 上游基线版本号 | `0.19.4-beta`（见仓库根 `version` 文件） |
| 本仓库工作分支 | `dev` |
| 发布 tag | `v0.19.4-beta-toconnect` |

> 说明：上游 `main` 分支当前停留在 **v0.19.2**，`0.19.4-beta` 在 **`dev`** 分支上。
> 因此本仓库以 `dev` 为基线，而不是 `main`。

---

## 2. 相对上游的定制改动

> 全部改动都可以通过 `git diff upstream/dev` 查看。目前**只改了 2 个 Go 源文件**（外加发布工作流）。

### 2.1 `server/service/groups.go`

新增方法 `GroupNamesForUser(username string) []string`：

- 逻辑：按用户名查用户 → 取 `user.Groups` 白名单 → 与 `GetGroupNamesNormal()`（启用且非隐藏组）求交集，保持原顺序。
- 语义：用户不存在 / 用户名为空 / 无所属可见组 → 返回空切片，调用方退回「全部组」。
- 复用已有依赖：`s.users.GetByUsername`（`dbdata.UserStore`）、`s.groups.GetGroupNamesNormal`（`dbdata.GroupStore`）。

### 2.2 `server/handler/link_auth.go`

在 `handleInit()` 返回「组选择表单」之前，增加按用户名过滤（**纯新增分支**）：

- 触发条件：`cr.Auth.Username != ""` 且 UA 含 **`toconnect`**（`strings.Contains(cr.UserAgent, "toconnect")`）。
  - 客户端 UA 形如 `OpenConnect ToConnect Windows_amd64 vX.Y.Z`，`toconnect` 是客户端专为服务端识别而拼入的标识；
  - 原生 OpenConnect 客户端 UA 为 `OpenConnect v9.21 ...`，**不含** `toconnect` → 不进入此分支，认证逻辑保持原样；
  - UA 已由 `parseLinkAuthRequest()` 统一转小写，故直接按小写子串匹配即可。
- 命中时把表单里的 `Groups` 换成 `GroupNamesForUser(...)` 的结果。
- 未命中（用户名错/为空/无授权组）→ 保持原有「全部启用组」行为，交给后续认证报错。
- 该文件原有的「UA 含 `openconnect` 且已带 `group-select` 时只回该组」逻辑属上游代码，**保持不动**。

> 注意：本分支**只对 ToConnect 客户端生效**，不影响 RemLink 兼容的原生 OpenConnect 客户端、也不影响 AnyConnect。
> AnyConnect 走 WebAuth 网页流程，其组过滤由上游独立的 `EnableWebAuthGroupFilter` 开关控制，两者互不影响。

### 2.3 `.github/workflows/release.yml`

为「不依赖上游账号的凭证」而做的改造（发布到本仓库）：

- 移除 **Docker Hub 登录 / 镜像推送**（上游用的是 `wsczx` 的 `DOCKERHUB_TOKEN`，本仓库没有）。
- 改为**本地按架构构建镜像并从镜像中提取裸二进制**：
  - `docker buildx build --platform linux/amd64|linux/arm64 --load`
  - `docker create` + `docker cp <容器>:/app/remlink` 提取出 `remlink-amd64` / `remlink-arm64`。
- 发布目标改为 `owner: yydylab / repo: ToConnect-Server`。
- 移除 Gitee 镜像同步等与上游账号相关的内容。

---

## 3. 功能原理（协议层）

OpenConnect 原生客户端的认证握手大致是：

1. 客户端发 `<config-auth type="init">`；
2. 服务端返回「组选择」表单（`<config-auth type="auth-reply">` 之前的那一步）；
3. 客户端发 `<config-auth type="auth-reply">`，其中带 `<auth><username><password>` 与 `<group-select>`；
4. 服务端校验完成，进入隧道。

上游的组合是「先返回所有组 → 用户手工挑 → 再认证」。
本改动让 ToConnect 桌面客户端在**第 1 步的 init 报文里就带上 `<auth><username>`**，
服务端在第 2 步直接回**该账号实际授权的组**：

- 只关联 1 个组 → 表单只含 1 个，客户端可自动选中并继续；
- 关联多个组 → 仍按归属列出（避免选到不属于自己的组），客户端可用默认/记忆策略；
- 与「先认证一次拿到用户名再过滤」相比，**不需要多一次认证往返**，也不需要服务端为此保持会话状态。

> 与上游历史版本的关系：旧 fork 上那次改动（commit `fda74cf`，v0.20.4）实现的是同一条思路，
> 本次是在上游重构后的 `dev` 分支（service + store 分层）上重新落地。

---

## 4. 已知限制

- **官方 libopenconnect 未提供 `setUsername` 接口**：init 阶段无法携带用户名。
  因此 **Android / 基于官方 libopenconnect 的第三方客户端** 无法走本过滤路径，
  只能退化为「返回全部组 + 客户端逐组轮试」。
- 本改动对 **ToConnect 桌面客户端（Windows）** 生效，其 `vpn.js` 的组拉取请求里已带 `<auth><username>`。
- 若上游在 `handleInit` 附近继续重构，合并时需要重新确认过滤插入点。

---

## 5. 构建与发布

### 5.1 云端（推荐，本仓库正式发布方式）

工作流：`.github/workflows/release.yml`

- 触发方式：
  - **打 tag**（`v*`）自动触发；或
  - 手动 `workflow_dispatch`（可选填 `build_tag`）。
- 步骤：构建前端（`yarn build`，产物输出到 `web/ui`）→ Docker 按 `linux/amd64`、`linux/arm64` 分别构建 → 提取 `/app/remlink` → 发布到 GitHub Release。
- 产物：Release 资产 `remlink-amd64`、`remlink-arm64`（裸二进制，供在线升级/手动下载）。
- **不需要任何额外 Secret**（使用仓库自带的 `GITHUB_TOKEN`）。

发布某版本：

```bash
git tag v0.19.4-beta-toconnect
git push origin v0.19.4-beta-toconnect
```

### 5.2 本地构建

- **必须在 Linux / Docker 环境编译**：服务端依赖 Linux 专有系统调用（如 `syscall.Statfs`、iptables/nftables），
  在 Windows 上直接 `go build` 会失败。
- 原生编译：`bash scripts/build_local.sh [amd64|arm64] [noupx]`（需本机装 Go 1.26）。
- Docker 编译：`bash scripts/build_docker.sh`。

> 上游遗留的 `scripts/release.sh` 仍引用 `wsczx/remlink` 镜像名，本仓库的云端发布已不再调用它，
> 仅在需要时按需改造。

---

## 6. 后续如何跟随上游迭代

```bash
# 1. 拉取上游最新
git fetch upstream

# 2. 把本地 dev 变基/合并到上游 dev 之上
git checkout dev
git rebase upstream/dev        # 或 git merge upstream/dev

# 3. 冲突大概率只出现在以下 2 个文件，按本文件第 2 节的说明解决：
#    - server/service/groups.go
#    - server/handler/link_auth.go

# 4. 推送并重新打 tag 触发构建
git push origin dev
git tag v<新版本号>-toconnect
git push origin v<新版本号>-toconnect
```

升级时还需要留意：

- 上游 `version` 文件决定二进制自报版本号与 CHANGELOG 段落匹配，发布 tag 建议用 `v<版本号>-toconnect` 以便与本仓库区分。
- 若上游改了 `handleInit` 的组表单结构，需重新确认 `GroupNamesForUser` 的调用点。
- 前端产物目录约定为 `web/ui`（`web/vue.config.js` 的 `outputDir`），Dockerfile 会把它拷到 `server/ui` 供 `//go:embed` 嵌入。

---

## 7. 改动清单速查

| 文件 | 改动 | 目的 |
| --- | --- | --- |
| `server/service/groups.go` | 新增 `GroupNamesForUser` | 按用户名解析其可见组 |
| `server/handler/link_auth.go` | `handleInit` 中按用户名过滤组表单 | OpenConnect 原生客户端自动选组 |
| `.github/workflows/release.yml` | 去 Docker Hub、本地按架构构建、发布到本仓库 | 无人值守出二进制并发布 Release |
| `handoff.md` | 本文件 | 交接与迭代说明 |
