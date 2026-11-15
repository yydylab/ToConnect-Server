# RemLink-Server 项目交接文档

> 本文档记录 RemLink-Server 的所有开发操作、决策依据与踩坑经验，供项目交接使用。
> **每次改动必须追加记录，不可删除历史条目。**

- 仓库：`https://github.com/yydylab/RemLink-Server`（私有）
- 上游：`wsczx/RemLink-Server`（原作者）
- 当前基线版本：`0.20.4`
- 技术栈：Go 1.26（后端）+ Vue 2 / Element UI（`web/` 前端 SPA）

---

## 一、项目结构速览

```
remlink-server/
├── server/                  # Go 后端（主模块 github.com/wsczx/remlink）
│   ├── main.go              # 入口，//go:embed ui 嵌入前端产物
│   ├── handler/             # HTTP 处理：认证、隧道、门户、WebAuth
│   ├── auth/                # 认证管道（pipeline）、各组认证方式
│   ├── dbdata/              # 数据模型与持久化（含用户操作日志）
│   ├── sessdata/            # VPN 会话数据
│   ├── admin/               # 后台管理 API
│   ├── webvpn/              # WebVPN 代理
│   ├── base/                # 配置、日志、系统操作
│   └── pkg/                 # 通用工具
├── web/                     # Vue 2 前端源码
│   └── src/pages/WebAuth.vue  # ★ WebAuth 认证页（本次主要改动）
├── scripts/
│   ├── build_web.sh         # 前端构建：web/ui → server/ui
│   └── build_docker.sh      # Docker 镜像构建
├── Makefile
└── version                  # 版本号（发版用）
```

### 关键构建链路

前端产物路径是**两级**的，容易踩坑：

```bash
cd web && npm run build      # 产物在 web/ui/
cp -r web/ui/. server/ui/    # 必须复制到 server/ui，否则 go build 报
                             # "pattern ui: no matching files found"
```

`scripts/build_web.sh` 已封装上述两步，但它依赖 Docker + node:16-alpine。

---

## 二、工作记录

### 2026-11-15 · v0.20.1 ～ v0.20.4（WebAuth 页面迭代：返回上一步）

这一段是连续四轮小迭代，都只改 `web/src/pages/WebAuth.vue`，
最终形态：**认证页左上角一个「上一步」按钮，支持重选用户组**。

#### v0.20.1：新增「返回上一步」

**需求**：用户在密码页发现用户组选错了，要能退回去重选。

**实现**（纯前端，不调服务端接口）：

1. 新增 `stepHistory` 栈，在 `enter*` 系列函数里 `pushHistory()` 记录**上一个**界面
2. `canGoBack` 计算属性（栈非空且非 loading）
3. `backLabel` 按上一界面给出具体文案
4. `goBack()`：弹栈 → 切回上一界面 → 清空密码/验证码/错误提示
5. 卡片左上角 `.back-btn`，绝对定位，不占文档流

**关键设计：为什么不调服务端接口**

服务端认证管道是**有状态**的（`StepIdx` / `PassedSteps`），一旦提交凭据
就可能推进步骤。若为了"返回"去调服务端接口，会污染管道状态。

而用户"选错用户组想重选"这个场景，只需回到选组界面重新选——选完走
`submitGroup` → 服务端按新组**重建管道**，状态自然重置。
因此返回做成纯前端状态回退是正确且安全的。

**表单保留策略**：返回时**不清空用户名**（用户可能只想重选组），
但清空密码与验证码（避免误以为已填过）。

#### v0.20.2：尝试新增「重选服务器」（后于 v0.20.3 移除）

用户提出「认证页发现网关选错要能回客户端换」，当时实现了跨进程信令方案：

```
认证页 --POST /web-auth/cancel--> 服务端（作废认证会话）
认证页 --POST localhost:29786/api/cancel--> 客户端（取消连接 + 关登录窗）
```

为此新增了 `WebAuthCancel`（`handler/link_webauth.go`）、
`/web-auth/cancel` 路由、客户端 `/api/cancel` 端点。

**同时新增了「更改用户名」**：选组页加「当前用户：xxx [更改]」行
（因默认配置下 `EnableWebAuthGroupFilter` 关闭，`/web-auth/start` 直接返回
全量组列表，**不经过 identify 页**，用户从选组页直接开始，原设计没有改用户名的入口）。

#### v0.20.3：移除「重选服务器」

用户实测后认为没必要（客户端主界面本来就能换服务器，多一个入口反而增加认知负担）。

**删除清单**（四处全清，避免留死接口）：

| 位置 | 删除项 |
|---|---|
| `WebAuth.vue` | `.top-actions` 容器、`reselectServer()`、`.back-btn-step`、「重选服务器」按钮 |
| `handler/link_webauth.go` | `WebAuthCancel` 函数 |
| `handler/server.go` | `/web-auth/cancel` 路由 |
| `client/internal/app/sso_callback.go` | `/api/cancel` 端点、`handleCancelAuth` |

样式回退：`.back-btn` 恢复 `position:absolute; top:16px; left:16px`，
不再依赖 `.top-actions` flex 容器。

#### v0.20.4：移除「更改用户名」

用户进一步简化，只保留「重选用户组」。

**删除清单**（全部在 `WebAuth.vue`）：

| 类型 | 删除项 |
|---|---|
| 模板 | `.current-user-row`（「当前用户：xxx [更改]」/「使用指定账号登录」） |
| computed | `currentUsername()` |
| methods | `changeUsername()` |
| 样式 | `.current-user-row` / `.current-user-name` / `.current-user-change` |
| `backLabel` 分支 | `identify` / `credentials` → 「更改用户名」 |

#### 最终形态（v0.20.4）

`backLabel` 只剩三个分支：

| 上一步是 | 按钮显示 |
|---|---|
| `select_group` | **重选用户组** |
| `sms_phone` | 重填手机号 |
| 其他 | 上一步 |

**保留的核心能力**：`stepHistory` / `goBack()`（`select_group` 分支完整）/
`canGoBack` / `pushHistory()`（5 处 `enter*` 调用）。

#### 验证方式（重要，勿只看编译）

`go:embed` 的资源在二进制中**压缩存储**，`grep` 二进制搜不到前端字符串是正常的。
正确验证方式：**启动服务，wget 取实际 JS chunk，再 grep 该文件**。

```sh
# 容器内
(/dist/remlink --admin_addr :8818 --db_source /tmp/r.db &) ; sleep 7
wget -q -O /tmp/i.html --no-check-certificate https://127.0.0.1:443/ui/
JS=$(grep -oE 'js/chunk-xxxx[a-z0-9.]*\.js' /tmp/i.html | head -1)
wget -q -O /tmp/y.js --no-check-certificate "https://127.0.0.1:443/ui/$JS"
grep -c 'goBack' /tmp/y.js        # 应为 1
grep -c 'changeUsername' /tmp/y.js # 应为 0
```

v0.20.4 实测：`changeUsername=0`、`currentUsername=0`、`goBack=1`、
`pushHistory=1`、`重选用户组=1`，全部符合预期。

#### 配套的客户端改动

这一段的服务端改动需要客户端配合，详见 remlink-client 的 handoff：

| 客户端版本 | 配套内容 |
|---|---|
| 1.0.28 | 修复 Windows 登录窗口卡顿（SetURL/Show 顺序 + 窗口背景改白） |
| 1.0.29 | 新增客户端 `/api/cancel` 端点（v0.20.3 已随之删除） |
| 1.0.30 / 1.0.31 | 仅版本号跟进（客户端代码未变） |

### 2026-11-15 晚 · v0.20.0 发布（按钮配色 + 版本号 + UA 端到端验证）

#### 改动 1：主按钮改回淡蓝色

用户否决了上一版的绿色按钮（「淡绿色不好看」），改为淡蓝 `#5B9BF8`。

```css
.webauth-card .el-button--primary {
  background: #5b9bf8;
  border-color: #5b9bf8;
}
.webauth-card .el-button--primary:hover,
.webauth-card .el-button--primary:focus {
  background: #7db0fa;
  border-color: #7db0fa;
}
.webauth-card .el-button--primary.is-disabled,
.webauth-card .el-button--primary.is-disabled:hover {
  background: #bfd8fd;
  border-color: #bfd8fd;
}
```

**注意**：用户组**选中态仍是绿色** `#10b981`，用户只对按钮提了意见，未要求改选中态。
改动后 `chunk-*.css` 中同时存在 `5b9bf8`（按钮）与 `10b981`（选中态），这是预期的。

#### 改动 2：版本号 0.19.2 → 0.20.0

- `version` 文件改为 `0.20.0`
- `CHANGELOG.md` 新增 `## v0.20.0` 段落（发版脚本按版本号提取 Release 正文）

#### 改动 3：UA 解析端到端验证（关键）

上一轮改了 `ParseUserAgent` 但**未验证真实 UA 是否匹配**。本轮用实际 UA 跑通：

| UA | 操作系统 | 客户端 | 版本 |
|---|---|---|---|
| `AnyConnect RemLink/1.0.26 Android_arm64 4.10.07062` | Android | **RemLink** | **1.0.26** |
| `AnyConnect RemLink/1.0.26 Windows_amd64 4.10.07062` | Windows | **RemLink** | **1.0.26** |
| `AnyConnect Android 5.1.19.1915`（Cisco 原生） | Android | AnyConnect | 5.1.19.1915 |
| `AnyConnect Android_arm64 4.10.07062`（旧客户端） | Android | AnyConnect | 4.10.07062 |

**结论**：Cisco 原生客户端与旧 RemLink 客户端不受影响，向后兼容成立。

`dbdata/user_act_log_test.go` 补充了 1.0.26 的 Android / Windows 两个用例。

#### 关于「服务端读不到操作系统信息」的排查结论

用户反馈审计日志显示 `型号: android / 16.0.10.600`、客户端 `AnyConnect 4.10.07062`。

**根因不在服务端，而在客户端**（见 remlink-client handoff.md 的 1.0.26 记录）：

1. 审计日志的「型号」取自 `device-id` 的 `device-type` 属性，
   客户端当时上报的是 `device-type="android"`（应为机型 `OPPO PLA110`）
2. 「客户端版本」取自 UA，客户端因 `initCfg()` 未执行导致 `ClientName` 为空，
   UA 退化成纯 `AnyConnect Android_arm64 4.10.07062`，无 `RemLink/` 标识

**服务端无需再改**，只要客户端按 1.0.26 正确上报即可。

#### Cisco 原生客户端的信息来源（对比参考）

Cisco 会额外发送一组 `X-Anyconnect-Identifier-*` HTTP 头：

```
X-Anyconnect-Identifier-Clientversion: 5.1.19.1915
X-Anyconnect-Identifier-Devicetype: OPPO PLA110
X-Anyconnect-Identifier-Platform: android
X-Anyconnect-Identifier-Platformversion: 16
X-Anyconnect-Identifier-Device-Uniqueid: 18A29A37...
```

**但 remlink-server 不读这些头**（已全仓 grep 确认无 `X-Anyconnect-Identifier` 引用），
信息全部来自 `device-id` 元素本身：

```xml
<device-id computer-name="OPPO-Reno14"      ← 主机名
           device-type="OPPO PLA110"        ← 型号（服务端 Type() 取它）
           platform-version="16"            ← 系统版本
           unique-id="18A2...">android</device-id>
                                            ↑ 文本是平台标识（服务端 OS() 取它）
```

因此客户端只要把 `device-id` 的属性填对即可，**不需要**模拟 Cisco 的额外头。

### 2026-11-15 · 客户端身份识别 + WebAuth 页面改版（未发版）

**背景**：配套客户端 `remlink-client` 已迭代到 1.0.24，但服务端审计日志显示：

| 字段 | 实际显示（错误） | 期望显示 |
|---|---|---|
| 操作系统 | Android | Android ✅（本来就对） |
| 型号 | `android` | `OPPO PLA110` |
| 客户端版本 | `AnyConnect 4.10.07062` | `RemLink Client v1.0.25` |

同时用户要求 WebAuth 登录页改为白色背景、用户组不出现滚动条。

---

#### 改动 1：服务端识别 RemLink 客户端并取其真实版本

**问题定位过程**

审计日志的三个字段来源不同，必须分开看：

| 审计字段 | 来源 | 说明 |
|---|---|---|
| 操作系统 | `User-Agent` → `OSIdx()` | UA 含 "android" 即判定为 Android |
| **型号** | **`device-id` 的 `computer-name` 属性** | 客户端上报什么就显示什么 |
| **客户端版本** | **`User-Agent` 最后一段** | `ParseUserAgent()` 取空格分隔的最后一个片段 |

因此「版本显示 AnyConnect 4.10.07062」的根因在 UA，而不是 device-id。

原 `ParseUserAgent()` 逻辑：

```go
// 旧实现：直接取 UA 最后一个空格片段当版本
uaSlice := strings.Split(userAgent, " ")
ver = uaSlice[len(uaSlice)-1]   // "4.10.07062"
```

客户端 UA 为 `AnyConnect Android_arm64 4.10.07062`，末段就是伪装版本号。

**关键约束（务必理解，否则会改出 403）**

`handler/link_auth.go` 的 `LinkAuth` 有硬性 UA 校验：

```go
if !((strings.Contains(userAgent, "anyconnect") ||
      strings.Contains(userAgent, "openconnect") ||
      strings.Contains(userAgent, "anylink")) &&
     xAggregateAuth == "1" && xTranscendVersion == "1") {
    w.WriteHeader(http.StatusForbidden)   // 直接 403
    return
}
```

**结论**：UA 不能简单改成 `RemLink/1.0.25`，否则所有请求 403。
必须采用「兼容前缀 + 自身标识 + 伪装版本」的混合写法：

```
AnyConnect RemLink/1.0.25 Android_arm64 4.10.07062
└─ 前缀 ─┘ └── 自身标识 ──┘ └─ 平台 ─┘ └ 伪装版本 ┘
```

这样：
- 旧服务端：UA 仍含 `anyconnect`，校验通过；版本按末段解析为 `4.10.07062`（不完美但不影响连接）
- 新服务端：识别 `remlink`，从 `RemLink/1.0.25` 取真实版本

**服务端改动**

1. `server/dbdata/user_act_log.go` — `ParseUserAgent()`

   - 客户端判定新增 `remlink` 分支，且**必须排在 `anyconnect` 之前**
     （否则带 anyconnect 前缀的 RemLink UA 会被误判成 Cisco 客户端）
   - 版本提取新增优先级：先找 `remlink/<ver>` product/version 对，
     找不到再退回历史逻辑（末段）

   ```go
   switch {
   case strings.Contains(userAgent, "openconnect") || strings.Contains(userAgent, "open anyconnect"):
       client_idx = 2
   case strings.Contains(userAgent, "remlink"):   // ← 新增，必须在 anyconnect 前
       client_idx = 3
   case strings.Contains(userAgent, "anyconnect"):
       client_idx = 1
   case strings.Contains(userAgent, "anylink"):
       client_idx = 3
   }
   ```

2. `server/dbdata/user_act_log.go` — 新增正则

   ```go
   // 支持 RemLink/1.0.24 与 RemLink-Client/1.0.24 两种写法
   var uaVerPairRe = regexp.MustCompile(`remlink(?:-client)?/([0-9][0-9.]*)`)
   ```

3. `server/handler/link_auth.go` — UA 校验放宽

   ```go
   isAnyConnectCompat := strings.Contains(userAgent, "anyconnect") ||
       strings.Contains(userAgent, "openconnect") ||
       strings.Contains(userAgent, "anylink") ||
       strings.Contains(userAgent, "remlink")   // ← 新增，为未来去掉前缀留余地
   ```

**兼容性**：`client_idx = 3` 对应 `ClientOps[3] = "RemLink"`，该枚举本就存在
（原用于 anylink），前端无需改动即可显示「RemLink」。

**测试**：`dbdata/user_act_log_test.go` 新增 4 个用例：

```go
{name: "remlink android",
 args: args{userAgent: "anyconnect remlink/1.0.24 android_arm64 4.10.07062"},
 want: res{os_idx: 4, client_idx: 3, ver: "1.0.24"}},
{name: "remlink windows", ...},           // os_idx=1, ver=1.0.24
{name: "remlink-client 带连字符", ...},     // 验证 -client 后缀
{name: "remlink 无兼容前缀", ...},          // 未来形态
```

---

#### 改动 2：WebAuth 认证页改版（白色背景 + 三列无滚动）

**文件**：`web/src/pages/WebAuth.vue`（唯一改动的前端文件）

**需求**：白色背景；用户组布局不出现滚动条。

**改版前状态**

- 页面背景：深色渐变 `linear-gradient(135deg, #1b2138, #2a3a5c, #1a3668)`
- 卡片：`width: 420px`，`background: var(--bg-card)`
- 用户组：`grid-template-columns: 1fr 1fr`（两列）+
  **`max-height: 300px; overflow-y: auto`** ← 局部滚动条元凶
- 图标：5 种彩色（蓝/绿/黄/红/紫）
- 按钮：Element UI 默认蓝 `#409EFF`

**改版后**

| 项 | 改前 | 改后 | 理由 |
|---|---|---|---|
| 页面背景 | 深色渐变 | `#f1f5f9` 浅灰蓝 | 白色留白观感，符合企业登录页习惯 |
| 卡片背景 | `var(--bg-card)` | `#fff` | 显式白色，不依赖主题变量 |
| 卡片宽度 | 420px | 640px | 三列后需更宽，否则组名折行 |
| 卡片阴影 | 白描边 | 柔和投影 | 浅色背景上白描边不可见 |
| 用户组列数 | 2 列 | **3 列** | 4~9 个组可在 1~3 行排完 |
| 用户组滚动 | `max-height:300px` + `overflow-y:auto` | **无限制、无 overflow** | 彻底去掉局部滚动条 |
| 卡片内边距 | `18px 12px 14px` | `14px 10px 12px` | 压缩行高，保证 9 组一屏放下 |
| 图标配色 | 5 色 | 统一绿色渐变 | 原彩色与「选中=绿色」语义冲突，红黄易被误读为警告 |
| 选中态 | 蓝色 `var(--color-primary)` | 绿色 `#10b981` / 底色 `#ecfdf5` | 品牌色统一 |
| 主按钮 | Element 默认蓝 | 绿色 `#10b981` | 与选中态一致 |

**关键 CSS**

```css
/* 去滚动条的核心：不设 max-height / overflow */
.group-grid {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 10px;
  margin-bottom: 20px;
  padding: 2px;
}
```

**移动端保持不变**：`@media (max-width: 480px)` 里仍为单列
（`grid-template-columns: 1fr`）、卡片横排。手机上三列会挤成豆腐块，
单列横排更易点击。此处原有 `max-height: none` 保留，同样无滚动条。

**暗色模式不受影响**：文件末尾 `html.dark .xxx` 的覆盖规则完整保留，
深色主题下仍是原深色方案。

---

#### 改动 3：客户端上报真实设备型号（配套改动，在 remlink-client 仓库）

服务端只能显示客户端上报的内容，因此型号问题必须在客户端修。

**根因**：`sslcon/auth/auth.go` 的 `init()` 中，Android 分支硬编码

```go
Prof.ComputerName = "Android"    // ← 型号显示 "Android" 的来源
Prof.PlatformVersion = ""        // ← 系统版本为空的来源
Prof.DeviceType = runtime.GOOS   // → "android"
```

因为 `elastic/go-sysinfo` 在 Android 上不可用（`Host()` 返回 nil），
Go 侧根本拿不到机型。

**客户端改动**

| 文件 | 改动 |
|---|---|
| `sslcon/base/config.go` | 新增 `ClientName` / `ClientVersion` / `DeviceModel` / `DevicePlatform` / `DeviceUniqueID` 字段 |
| `sslcon/utils/utils.go` | `SetCommonHeader` 拼装混合 UA；新增 `clientIdentityToken()` |
| `sslcon/auth/auth.go` | Android 分支读 `base.Cfg.DeviceModel/DevicePlatform`；新增 `ApplyDeviceInfo()` 供 JNI 注入后同步 |
| `main_android.go` | 新增 JNI `nativeSetDeviceInfo`；`main()` 用构建版本覆盖 `ClientVersion` |
| `main_desktop.go` | 同上（桌面端版本同步） |
| `WailsBridge.java` | 新增 `nativeSetDeviceInfo` 声明 |
| `RemLinkApp.java` | `onCreate` 调 `injectDeviceInfo()`，从 `Build.MODEL` / `Build.DISPLAY` 采集 |

**型号拼接规则**（`RemLinkApp.buildDeviceModel`）

- OPPO 的 `Build.MODEL` 是 `PLA110`（无品牌前缀）→ 补成 `OPPO PLA110`
- 小米的 `Build.MODEL` 已含品牌（`Xiaomi 14`）→ 不重复追加
- 判断方式：`model.toLowerCase().startsWith(brand.toLowerCase())`

**系统版本提取规则**（`buildPlatformVersion`）

- ColorOS 的 `Build.VERSION.RELEASE` 只有 `16`（主版本）
- `Build.DISPLAY` 形如 `PLA110_16.0.10.600(CN01)`
- 用正则 `(\d+\.\d+\.\d+(?:\.\d+)?)` 取 `16.0.10.600`，取不到退回 RELEASE

**设备唯一标识**

Android 10+ 无法读 IMEI/序列号，改用应用私有随机 UUID
（`SharedPreferences: remlink_device/install_id`），首次生成后持久化。
作用仅是让服务端区分同一账号下的不同设备，不涉及隐私硬件标识。

**验证结果**

改版后审计日志应为：

| 字段 | 值 |
|---|---|
| 操作系统 | Android |
| 型号 | OPPO PLA110 |
| 系统版本 | 16.0.10.600 |
| 客户端 | RemLink |
| 版本 | 1.0.25 |

---

## 三、构建与测试

### 单文件二进制（最终交付形态）

服务端最终交付物是一个**单文件可执行二进制**，产物固定在 `dist/remlink`。

```bash
# 完整构建（前端 + 二进制，含 UPX 压缩）
make binary

# 仅重编二进制（前端已构建过）
make bin-only
# 或直接调用脚本
bash scripts/build_binary.sh
```

产物：`dist/remlink`，Linux amd64，约 14 MB（UPX 压缩前 38.7 MB）。

**脚本做了什么**（`scripts/build_binary.sh`，对齐官方 `docker/init_build.sh`）：

| 参数 | 作用 |
|---|---|
| `CGO_ENABLED=0` | 纯静态链接，产物不依赖 glibc/musl，可直接丢到任意 Linux |
| `-trimpath` | 去掉本地绝对路径，产物可复现 |
| `-ldflags "-s -w"` | 剥符号表与调试信息 |
| `-X main.appVer` / `commitId` / `buildDate` | 注入版本、commit、构建时间 |
| `upx --best` | 压缩体积（容器内 `apk add upx`） |

**版本信息验证**：

```bash
./remlink -v
# RemLink v0.19.2 build on go1.26.4 [linux, amd64] date:2026-11-15T17:38:52+08:00 commit_id(0b4b3569...)
```

**参数**：

```bash
bash scripts/build_binary.sh              # 默认 linux/amd64 + UPX
bash scripts/build_binary.sh amd64 noupx  # 跳过 UPX（体积大但启动略快）
bash scripts/build_binary.sh arm64        # 交叉编译 arm64
```

**真机验证结果**（Docker 容器内实际运行）：

| 检查项 | 结果 |
|---|---|
| ELF 格式 | `ELF 64-bit LSB executable, x86-64` ✅ |
| `remlink -v` | 版本/commit/日期全部正确 ✅ |
| `remlink -h` | 命令与参数列表完整 ✅ |
| 首次启动 | 生成管理员账号与初始密码 ✅ |
| nftables 防火墙初始化 | ✅ |
| 管理后台端口监听 | `Listen admin :8802` ✅ |
| VPN 服务端口监听 | `listen server :443` ✅ |
| 自动签发证书 | `Load Certificate: localhost` ✅ |
| SIGTERM 正常退出 | `Get signal: terminated` → `Stop` ✅ |

> 容器内测试需加 `--privileged` 才能创建 TUN；不加会报
> `link_tun.go:23 [Fatal] open tun err: no such file or directory`，
> 这是环境缺 `/dev/net/tun`，**不是二进制的问题**。

### 后端编译（Windows 上无法直接编译！）

服务端依赖 Linux 专有系统调用（`syscall.Statfs`、iptables、nftables），
**在 Windows 上 `go build` 必然失败**：

```
base\restart.go:34:18: cannot use fd (variable of type int) as syscall.Handle value
base\upgrade.go:432:16: undefined: syscall.Statfs_t
```

必须用 Docker 容器：

```powershell
docker run --rm -v "C:\path\to\remlink-server\server:/src" -w "/src" \
  -e GOFLAGS=-mod=mod golang:1.26.2-bookworm go build -o /tmp/remlink-bin .
```

运行测试同理：

```powershell
docker run --rm -v "C:\path\to\remlink-server\server:/src" -w "/src" \
  -e GOFLAGS=-mod=mod golang:1.26.2-bookworm go test ./dbdata/ ./handler/
```

> 注意：Git Bash 下 `-w /src` 会被 MSYS 路径转换改写为
> `C:/Program Files/.../PortableGit/src`，报
> `working directory ... is invalid`。
> 解决方式二选一：改用 PowerShell 执行，或在命令前加 `MSYS_NO_PATHCONV=1`。
> `scripts/build_binary.sh` 已内置 `MSYS_NO_PATHCONV=1`。

### 前端构建

```bash
cd web
npm install                     # 首次
NODE_OPTIONS=--openssl-legacy-provider npm run build
cp -r web/ui/. ../server/ui/    # 必须复制，否则后端 embed 失败
```

**Node 17+ 必须加 `--openssl-legacy-provider`**，否则报
`error:0308010C:digital envelope routines::unsupported`
（旧版 webpack 用了 OpenSSL 3 已移除的 md4）。这是环境问题，与代码无关。

### 已验证

| 项目 | 结果 |
|---|---|
| `go build .`（容器内） | ✅ EXIT=0 |
| `go test ./dbdata/` | ✅ ok（含 4 个新增 RemLink UA 用例） |
| `go test ./handler/` | ✅ ok |
| 前端 `npm run build` | ✅ Compiled successfully |
| **单文件二进制 `dist/remlink`** | ✅ 14MB，启动/监听/退出全部正常 |
| 客户端桌面端编译 | ✅ |
| 客户端 Android `.so` 编译 | ✅ |

---

## 四、待办与注意事项

### 待验证（需真机）

1. 客户端连上后，审计日志是否显示 `OPPO PLA110` / `16.0.10.600` / `RemLink 1.0.25`
2. WebAuth 页白色背景与三列布局在手机内置浏览器中的实际观感
3. 用户组数量超过 9 个时的表现（应整页滚动，无局部滚动条）

### 已知限制

- **旧服务端 + 新客户端**：UA 仍含 `anyconnect`，能连，但版本显示 `4.10.07062`
- **新服务端 + 旧客户端**：正常工作，识别为 AnyConnect
- **UA 依赖是双向的**：改客户端 UA 必须同步改服务端校验，否则 403

### 代码约定

- `ParseUserAgent` 的 switch 分支顺序有语义：`openconnect` → `remlink` →
  `anyconnect` → `anylink`。**新增客户端类型时注意插入位置**，
  子串包含关系会导致误判。
- `ClientOps` 枚举（`dbdata/user_act_log.go`）索引与前端显示对应：
  `0=Unknown, 1=AnyConnect, 2=OpenConnect, 3=RemLink, 4=门户, 5=后台`。
  新增类型需同时改前端映射。
- 前端改动后**必须**重新 `npm run build` 并复制到 `server/ui`，
  否则后端 embed 的是旧产物。

---

## 五、变更索引

| 日期 | 内容 | 涉及文件 |
|---|---|---|
| 2026-11-15 | 识别 RemLink 客户端 + 取真实版本 | `dbdata/user_act_log.go`、`handler/link_auth.go`、`dbdata/user_act_log_test.go` |
| 2026-11-15 | WebAuth 页白底 + 三列无滚动 | `web/src/pages/WebAuth.vue` |
| 2026-11-15 | （客户端）上报真实机型与版本 | 见 remlink-client 仓库 handoff.md |
| 2026-11-15 | **新增单文件二进制构建** | `scripts/build_binary.sh`（新建）、`Makefile` |
| 2026-11-15 | **v0.20.0**：按钮改淡蓝、版本号升级、UA 端到端验证 | `web/src/pages/WebAuth.vue`、`version`、`CHANGELOG.md`、`dbdata/user_act_log_test.go` |
| 2026-11-15 | **v0.20.1**：认证页新增「返回上一步」（`stepHistory` + `goBack`） | `web/src/pages/WebAuth.vue` |
| 2026-11-15 | **v0.20.2**：新增「重选服务器」（跨进程信令）+「更改用户名」 | `WebAuth.vue`、`link_webauth.go`、`server.go` |
| 2026-11-15 | **v0.20.3**：移除「重选服务器」及其全部接口 | `WebAuth.vue`、`link_webauth.go`、`server.go` |
| 2026-11-15 | **v0.20.4**：移除「更改用户名」，仅保留「重选用户组」 | `web/src/pages/WebAuth.vue`、`version` |

### 构建产物说明

- `dist/remlink` —— 单文件可执行二进制，**不入库**（`.gitignore` 已含 `dist`）
- `web/ui`、`server/ui` —— 前端构建产物，**不入库**
- 需要二进制时执行 `make binary` 重新生成，或从发布页下载