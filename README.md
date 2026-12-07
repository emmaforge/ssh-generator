# ssh生成器

带交互面板的 SSH / JWT / PEM 密钥生成器，一条命令跑起来，一步一步选，生成完在 `/root` 下建同名文件夹，密钥放里面。

私钥全程本地生成（`ssh-keygen` / `openssl`），不联网，不上传，关掉就没人能找回，妥善保管。

## 安装

在服务器上用 root 跑：

```bash
curl -fsSL https://raw.githubusercontent.com/emmaforge/ssh-generator/main/ssh-keygen-panel.sh -o /usr/local/bin/ssh-keygen-panel
chmod +x /usr/local/bin/ssh-keygen-panel
ssh-keygen-panel
```

也可以先下载到当前目录再跑：

```bash
curl -fsSL https://raw.githubusercontent.com/emmaforge/ssh-generator/main/ssh-keygen-panel.sh -o ssh-keygen-panel.sh
chmod +x ssh-keygen-panel.sh
sudo bash ssh-keygen-panel.sh
```

需要 `openssh-client`（`ssh-keygen`）、`openssl`、`python3`（只在选 JWK 格式时用，标准库，不用装额外包）。有 `whiptail` 会弹图形菜单，没有就走文本菜单，功能一样。

## 用法：逐级选择

不做左右分栏，单列一步一步往下选：

1. **第 1 步 · 密钥类型**
   - `RSA`：通用性最好，JWT 签名、API 认证都行
   - `Ed25519`：首选，又快又安全，现代系统都支持
   - `ECDSA`：椭圆曲线，JWT 签名常用
   - `symmetric`：对称密钥，AES / HMAC 用的随机密钥

2. **第 2 步 · 长度 / 曲线**（按第 1 步变）
   - RSA：`2048`（推荐） / `3072` / `4096`
   - Ed25519：固定 `256` 位，不用选
   - ECDSA：`P-256` / `P-384` / `P-521`
   - 对称密钥：`128` / `192` / `256`（推荐）

3. **第 3 步 · 输出格式**（按第 1 步变）
   - 非对称：`SSH`（默认，OpenSSH 格式） / `PEM` / `PKCS#8` / `JWK`
   - 对称密钥：`Base64`（默认） / `Hex` / `JWK`
   - 注：`PEM` 只对 RSA 有真意义，Ed25519 / ECDSA 选 PEM 会自动改回 SSH。

4. **第 4 步 · 输入名称**
   - 只能用字母、数字、`. _ -`，1–64 个字符，不能含 `/` 和空格。
   - 在 `/root` 下生成同名文件夹，密钥放里面。
   - 例如输入 `myserver`，就是 `/root/myserver/`，里面是 `myserver` 和 `myserver.pub`。

5. **第 5 步 · 密码 / 注释**（对称密钥跳过这步）
   - 私钥密码：留空就是不设密码，设了每次用都要输。
   - 注释：默认 `<名称>@主机名-日期`，可改。
   - 还会问要不要把公钥追加到 `/root/.ssh/authorized_keys`（本机免密登录用）。

选完就生成，面板会显示指纹、公钥内容和保存路径。

## 生成完长什么样

输入 `myserver`，选 Ed25519 + SSH：

```
/root/myserver/
├── myserver      # 私钥，600，千万别发给别人
└── myserver.pub  # 公钥，644
```

选 JWK 会多两个文件：`myserver.jwk.json`（私钥 JWK，600）和 `myserver.pub.jwk.json`（公钥 JWK，644），私钥本身还是 OpenSSH 格式的 `myserver`，SSH 登录照常用。

对称密钥选 Base64 / Hex：

```
/root/sym1/
└── sym1.key      # 密钥，600
```

对称密钥选 JWK：

```
/root/sym1/
├── sym1.key        # Base64 密钥，600
└── sym1.jwk.json   # {"kty":"oct","k":"..."}，600
```

文件夹是 `700`，私钥 `600`，公钥 `644`，都是自动设好的。

## 非交互用法

不想进面板，也可以直接带参数跑：

```bash
# Ed25519，存 /root/myserver/
sudo bash ssh-keygen-panel.sh --type Ed25519 --format SSH --name myserver --no-passphrase --yes

# RSA 4096，JWK，带密码，存 /root/rsa1/
sudo bash ssh-keygen-panel.sh --type RSA --length 4096 --format JWK --name rsa1 --passphrase '你的密码' --yes

# ECDSA P-384，PKCS#8
sudo bash ssh-keygen-panel.sh --type ECDSA --length P-384 --format PKCS#8 --name ec1 --no-passphrase --yes

# 对称密钥 256 位，Base64
sudo bash ssh-keygen-panel.sh --type symmetric --length 256 --format Base64 --name sym1 --yes

# 生成后追加公钥到 /root/.ssh/authorized_keys
sudo bash ssh-keygen-panel.sh --type Ed25519 --name myserver --no-passphrase --add-authorized --yes
```

参数说明：`--type`、`--length`、`--format`、`--name`、`--root`（默认 `/root`，改根目录用它）、`--out`（直接指定完整保存目录，覆盖 `/root/<名称>/`）、`--comment`、`--passphrase` / `--no-passphrase`、`--add-authorized`、`--yes`（已存在同名文件时直接覆盖，不加会拒绝覆盖）。

## 生成完怎么用

```bash
# 看私钥 / 公钥
cat /root/myserver/myserver
cat /root/myserver/myserver.pub

# 把公钥装到别的服务器
ssh-copy-id -i /root/myserver/myserver.pub 用户名@服务器IP

# PuTTY 要用 .ppk
puttygen /root/myserver/myserver -o /root/myserver/myserver.ppk
```

## 安全提醒

- 私钥只保存在你自己的服务器上，生成器本身不保存、不上传任何密钥。
- 私钥丢了没法找回，删之前先备份好；私钥泄露了立刻换一把，旧公钥从所有服务器的 `authorized_keys` 里删掉。
- 在线生成器生成的私钥是在别人服务器上算出来的，能本地生成就别用在线的，这个脚本就是本地生成。
