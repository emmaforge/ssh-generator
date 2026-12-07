#!/usr/bin/env bash
# ssh生成器 · 交互面板 (v2.0)
# 单列逐级选择, 不做左右分栏:
#   第1步 密钥类型 -> 第2步 长度/曲线 -> 第3步 输出格式
#   -> 第4步 输入名称 -> 第5步 密码/注释 -> 生成
# 生成完在 root 目录建同名文件夹, 密钥放里面:
#   名称叫 myserver, 就是 /root/myserver/, 里面是 myserver / myserver.pub
#   (对称密钥是 myserver.key / myserver.jwk.json)
#
# 交互:  sudo bash ssh-keygen-panel.sh
# 非交互: sudo bash ssh-keygen-panel.sh --type ed25519 --format SSH \
#           --name myserver --no-passphrase --yes
# 全程本地 ssh-keygen / openssl, 私钥不联网, 不上传.
set -u
umask 077

VERSION="2.0.0"
ROOT_DIR="/root"
TYPE=""          # RSA | Ed25519 | ECDSA | symmetric
LENGTH=""        # RSA 2048/3072/4096 | ECDSA P-256/P-384/P-521 | symmetric 128/192/256
FORMAT=""        # SSH | PEM | PKCS#8 | JWK | Base64 | Hex
NAME=""          # 文件夹名, 也是密钥文件名
COMMENT=""
OUT_ROOT="$ROOT_DIR"
OUT_DIR=""
PASSPHRASE=""
PASSPHRASE_SET=0
ADD_AUTH="ask"
OVERWRITE=0
NONINTERACTIVE=0

die() { echo "错误: $*" >&2; exit 1; }
info() { echo "[*] $*"; }
ok() { echo "[OK] $*"; }
has() { command -v "$1" >/dev/null 2>&1; }

UI="text"
if [ -t 0 ] && [ -t 1 ]; then
  if has whiptail; then UI="whiptail"; elif has dialog; then UI="dialog"; fi
fi

usage() {
  cat <<'EOF'
用法: bash ssh-keygen-panel.sh [选项]
  --type TYPE      RSA | Ed25519 | ECDSA | symmetric (默认 Ed25519)
  --length LEN     RSA: 2048/3072/4096 | ECDSA: P-256/P-384/P-521
                   | 对称: 128/192/256 (Ed25519 固定 256, 不用给)
  --format FMT     非对称: SSH | PEM | PKCS#8 | JWK (默认 SSH)
                   对称: Base64 | Hex | JWK (默认 Base64)
  --name NAME      名称, 必填(交互时会问): 在 /root 下建 /root/<NAME>/,
                   密钥文件就叫 <NAME> / <NAME>.pub, 放里面
  --root DIR       根目录 (默认 /root)
  --out DIR        直接指定完整保存目录, 覆盖 /root/<NAME>/ 的默认
  --comment TEXT   注释 (默认 <NAME>@主机名-日期)
  --passphrase P   私钥密码 (不给则交互输入; --no-passphrase 为空)
  --no-passphrase  不设密码
  --add-authorized 生成后把公钥追加到 /root/.ssh/authorized_keys
  --yes            已存在同名文件夹/密钥时直接覆盖
  --help           显示本帮助
不带参数则进交互面板, 一步一步选.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --type) TYPE="$2"; shift 2;;
    --length) LENGTH="$2"; shift 2;;
    --format) FORMAT="$2"; shift 2;;
    --name) NAME="$2"; shift 2;;
    --root) OUT_ROOT="$2"; shift 2;;
    --out) OUT_DIR="$2"; shift 2;;
    --comment) COMMENT="$2"; shift 2;;
    --passphrase) PASSPHRASE="$2"; PASSPHRASE_SET=1; NONINTERACTIVE=1; shift 2;;
    --no-passphrase) PASSPHRASE=""; PASSPHRASE_SET=1; NONINTERACTIVE=1; shift;;
    --add-authorized) ADD_AUTH="yes"; shift;;
    --yes) OVERWRITE=1; shift;;
    --help|-h) usage; exit 0;;
    *) die "未知参数: $1, 用 --help 查看";;
  esac
done
[ -n "$NAME" ] || [ "$PASSPHRASE_SET" = 1 ] || [ "$ADD_AUTH" = "yes" ] || [ "$OVERWRITE" = 1 ] && NONINTERACTIVE=1

# ---------- 名称校验 ----------
valid_name() {
  case "$1" in
    ""|"."|".." ) return 1;;
    *[!A-Za-z0-9._-]* ) return 1;;
    * ) [ "${#1}" -le 64 ];;
  esac
}

# ---------- 文本交互 ----------
ask_text() {
  local prompt="$1" def="$2" ans=""
  if [ -n "$def" ]; then printf "%s [%s]: " "$prompt" "$def" >&2; else printf "%s: " "$prompt" >&2; fi
  IFS= read -r ans || true
  [ -z "$ans" ] && ans="$def"
  printf "%s" "$ans"
}
ask_pass_text() {
  local p1="" p2=""
  while :; do
    printf "私钥密码 (留空=不设密码, 输入不回显): " >&2
    IFS= read -rs p1 || true; echo >&2
    printf "再输一遍确认: " >&2
    IFS= read -rs p2 || true; echo >&2
    [ "$p1" = "$p2" ] && { PASSPHRASE="$p1"; PASSPHRASE_SET=1; return 0; }
    echo "两次不一致, 重新输." >&2
  done
}
ask_yesno_text() {
  local prompt="$1" def="$2" ans=""
  printf "%s [%s]: " "$prompt" "$def" >&2
  IFS= read -r ans || true
  [ -z "$ans" ] && ans="$def"
  case "$ans" in y|Y|yes|YES|是) return 0;; *) return 1;; esac
}
ask_name_text() {
  while :; do
    NAME=$(ask_text "第4步 · 名称 (在 /root 下建同名文件夹, 如 myserver)" "")
    if valid_name "$NAME"; then return 0; fi
    echo "名称只能用字母、数字、. _ - , 1-64 个字符, 不能含 / 和空格, 重新输." >&2
  done
}

# ---------- whiptail 交互 ----------
wt() { whiptail --title "ssh生成器 v$VERSION" "$@"; }

interactive() {
  if [ "$UI" = "whiptail" ] || [ "$UI" = "dialog" ]; then
    # 第1步 类型
    TYPE=$(wt --menu "第1步 · 密钥类型" 16 62 4 \
      "RSA" "通用性最好, JWT签名、API认证都行" \
      "Ed25519" "首选: 快、安全、现代系统都支持" \
      "ECDSA" "椭圆曲线, JWT签名常用" \
      "symmetric" "对称密钥: AES/HMAC 用的随机密钥" 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
    # 第2步 长度/曲线
    case "$TYPE" in
      RSA)
        LENGTH=$(wt --menu "第2步 · 密钥长度" 14 60 3 \
          "2048" "推荐, 平衡安全和性能" \
          "3072" "更强, 稍慢" \
          "4096" "最强, 生成最慢" 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
        ;;
      Ed25519) LENGTH="256"; wt --msgbox "第2步 · 长度固定 256 位, 不用选." 8 50;;
      ECDSA)
        LENGTH=$(wt --menu "第2步 · 曲线" 14 60 3 \
          "P-256" "最常用" \
          "P-384" "更强" \
          "P-521" "最强" 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
        ;;
      symmetric)
        LENGTH=$(wt --menu "第2步 · 密钥长度" 14 60 3 \
          "128" "AES-128" \
          "192" "AES-192" \
          "256" "推荐: AES-256" 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
        ;;
    esac
    # 第3步 输出格式
    if [ "$TYPE" = "symmetric" ]; then
      FORMAT=$(wt --menu "第3步 · 输出格式" 14 60 3 \
        "Base64" "默认, 最常用" \
        "Hex" "十六进制" \
        "JWK" "JSON Web Key, JWT 用" 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
    else
      FORMAT=$(wt --menu "第3步 · 输出格式" 16 62 4 \
        "SSH" "默认, OpenSSH 格式, SSH 登录用" \
        "PEM" "标准 Base64 编码, 兼容最好 (只 RSA 真 PEM)" \
        "PKCS#8" "现代标准私钥格式" \
        "JWK" "JSON Web Key, JWT 签名用" 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
    fi
    # 第4步 名称
    while :; do
      NAME=$(wt --inputbox "第4步 · 输入名称\n在 /root 下生成同名文件夹, 密钥放里面\n例如 myserver -> /root/myserver/" 12 60 "myserver" 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
      valid_name "$NAME" && break
      wt --msgbox "名称只能用字母、数字、. _ - , 1-64 个字符, 不能含 / 和空格." 8 55
    done
    # 第5步 密码/注释 (对称密钥跳过)
    if [ "$TYPE" != "symmetric" ]; then
      COMMENT=$(wt --inputbox "第5步 · 注释 (可空, 默认自动填)" 10 60 "${NAME}@$(hostname 2>/dev/null || echo host)-$(date +%Y%m%d)" 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
      local p1="" p2=""
      while :; do
        p1=$(wt --passwordbox "第5步 · 私钥密码 (留空=不设密码)" 10 60 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
        p2=$(wt --passwordbox "再输一遍确认" 10 60 3>&1 1>&2 2>&3) || { echo "已取消."; exit 0; }
        [ "$p1" = "$p2" ] && { PASSPHRASE="$p1"; PASSPHRASE_SET=1; break; }
        wt --msgbox "两次密码不一致, 重新输." 8 50
      done
      if wt --yesno "生成后把公钥追加到 /root/.ssh/authorized_keys ?\n(本机免密登录用, 对外发公钥不用选)" 10 60; then ADD_AUTH="yes"; else ADD_AUTH="no"; fi
    fi
  else
    echo "=== ssh生成器 v$VERSION · 逐级选择 ==="
    echo "第1步 · 密钥类型"
    echo "  1) RSA        通用性最好, JWT签名、API认证都行"
    echo "  2) Ed25519    首选, 快、安全"
    echo "  3) ECDSA      椭圆曲线, JWT签名常用"
    echo "  4) symmetric  对称密钥, AES/HMAC 用的随机密钥"
    local c=""; printf "选 [2]: "; IFS= read -r c || true
    case "${c:-2}" in
      1) TYPE="RSA";; 2) TYPE="Ed25519";; 3) TYPE="ECDSA";; 4) TYPE="symmetric";; *) die "无效选择";;
    esac
    case "$TYPE" in
      RSA)
        echo "第2步 · 密钥长度: 1) 2048 (推荐)  2) 3072  3) 4096"
        printf "选 [1]: "; IFS= read -r c || true
        case "${c:-1}" in 1) LENGTH="2048";; 2) LENGTH="3072";; 3) LENGTH="4096";; *) die "无效选择";; esac;;
      Ed25519) LENGTH="256"; echo "第2步 · 长度固定 256 位, 不用选.";;
      ECDSA)
        echo "第2步 · 曲线: 1) P-256  2) P-384  3) P-521"
        printf "选 [1]: "; IFS= read -r c || true
        case "${c:-1}" in 1) LENGTH="P-256";; 2) LENGTH="P-384";; 3) LENGTH="P-521";; *) die "无效选择";; esac;;
      symmetric)
        echo "第2步 · 密钥长度: 1) 128  2) 192  3) 256 (推荐)"
        printf "选 [3]: "; IFS= read -r c || true
        case "${c:-3}" in 1) LENGTH="128";; 2) LENGTH="192";; 3) LENGTH="256";; *) die "无效选择";; esac;;
    esac
    if [ "$TYPE" = "symmetric" ]; then
      echo "第3步 · 输出格式: 1) Base64 (默认)  2) Hex  3) JWK"
      printf "选 [1]: "; IFS= read -r c || true
      case "${c:-1}" in 1) FORMAT="Base64";; 2) FORMAT="Hex";; 3) FORMAT="JWK";; *) die "无效选择";; esac
    else
      echo "第3步 · 输出格式: 1) SSH (默认)  2) PEM  3) PKCS#8  4) JWK"
      printf "选 [1]: "; IFS= read -r c || true
      case "${c:-1}" in 1) FORMAT="SSH";; 2) FORMAT="PEM";; 3) FORMAT="PKCS#8";; 4) FORMAT="JWK";; *) die "无效选择";; esac
    fi
    ask_name_text
    if [ "$TYPE" != "symmetric" ]; then
      COMMENT=$(ask_text "第5步 · 注释" "${NAME}@$(hostname 2>/dev/null || echo host)-$(date +%Y%m%d)")
      ask_pass_text
      if ask_yesno_text "生成后把公钥追加到 /root/.ssh/authorized_keys ? (y/N)" "N"; then ADD_AUTH="yes"; else ADD_AUTH="no"; fi
    fi
  fi
}

# ---------- JWK 转换 (只用 python3 标准库, 解析 OpenSSH 私钥) ----------
write_jwk_helper() {
  cat > "$1" <<'PYEOF'
import sys, json, base64, struct
def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def rd(data, p):
    n = struct.unpack(">I", data[p:p+4])[0]; p += 4
    return data[p:p+n], p+n
def rd_str(data, p):
    b, p = rd(data, p); return b.decode(), p
def rd_mpint(data, p):
    b, p = rd(data, p)
    if b and b[0] == 0: b = b[1:]
    return b, p
def parse_openssh(path):
    raw = open(path, "rb").read()
    lines = [l for l in raw.splitlines() if l and not l.startswith(b"-----") and b":" not in l]
    # OpenSSH 私钥是 base64 块, 可能被 ssh-keygen 加了注释头, 用整体 base64 解码失败时逐行试
    import re
    blob = b"".join(lines)
    try:
        data = base64.b64decode(blob)
    except Exception as e:
        print(f"JWK: base64 解码失败: {e}", file=sys.stderr); sys.exit(1)
    if not data.startswith(b"openssh-key-v1\x00"):
        print("JWK: 不是未加密的 OpenSSH 私钥", file=sys.stderr); sys.exit(1)
    p = len(b"openssh-key-v1\x00")
    cipher, p = rd_str(data, p); kdf, p = rd_str(data, p)
    _, p = rd(data, p)  # kdfoptions
    nkeys = struct.unpack(">I", data[p:p+4])[0]; p += 4
    _, p = rd(data, p)  # 公钥段
    priv, p = rd(data, p)
    q = 0
    check1 = struct.unpack(">I", priv[q:q+4])[0]; q += 4
    check2 = struct.unpack(">I", priv[q:q+4])[0]; q += 4
    if check1 != check2:
        print("JWK: 私钥被密码加密, 先用无密码生成再转 JWK", file=sys.stderr); sys.exit(1)
    typ, q = rd_str(priv, q)
    if typ == "ssh-rsa":
        n, q = rd_mpint(priv, q); e, q = rd_mpint(priv, q); d, q = rd_mpint(priv, q)
        iqmp, q = rd_mpint(priv, q); pp, q = rd_mpint(priv, q); qq, q = rd_mpint(priv, q)
        priv_jwk = {"kty": "RSA", "n": b64u(n), "e": b64u(e), "d": b64u(d), "p": b64u(pp), "q": b64u(qq), "qi": b64u(iqmp)}
        pub_jwk = {"kty": "RSA", "n": b64u(n), "e": b64u(e)}
    elif typ == "ssh-ed25519":
        pub, q = rd(priv, q); sec, q = rd(priv, q)
        seed, pub2 = sec[:32], sec[32:]
        priv_jwk = {"kty": "OKP", "crv": "Ed25519", "x": b64u(pub), "d": b64u(seed)}
        pub_jwk = {"kty": "OKP", "crv": "Ed25519", "x": b64u(pub)}
    elif typ.startswith("ecdsa-sha2-"):
        curve, q = rd_str(priv, q); point, q = rd(priv, q); d, q = rd_mpint(priv, q)
        crv = {"nistp256": "P-256", "nistp384": "P-384", "nistp521": "P-521"}.get(curve, curve)
        # point 是 0x04 + x + y
        half = (len(point) - 1) // 2
        x, y = point[1:1+half], point[1+half:]
        priv_jwk = {"kty": "EC", "crv": crv, "x": b64u(x), "y": b64u(y), "d": b64u(d)}
        pub_jwk = {"kty": "EC", "crv": crv, "x": b64u(x), "y": b64u(y)}
    else:
        print(f"JWK: 不支持的类型 {typ}", file=sys.stderr); sys.exit(1)
    json.dump(priv_jwk, open(sys.argv[2], "w"), indent=2)
    json.dump(pub_jwk, open(sys.argv[3], "w"), indent=2)
    print("JWK OK")
parse_openssh(sys.argv[1])
PYEOF
}

# ---------- 主流程 ----------
has ssh-keygen || die "没找到 ssh-keygen, 先装 openssh-client (apt install openssh-client)"
has openssl || die "没找到 openssl"

if [ "$NONINTERACTIVE" = 0 ]; then
  interactive
fi

# 非交互默认值补齐
[ -z "$TYPE" ] && TYPE="Ed25519"
case "$TYPE" in
  RSA|Ed25519|ECDSA|symmetric) ;;
  rsa) TYPE="RSA";; ed25519) TYPE="Ed25519";; ecdsa) TYPE="ECDSA";;
  *) die "类型只支持 RSA / Ed25519 / ECDSA / symmetric";;
esac
case "$TYPE" in
  RSA) [ -z "$LENGTH" ] && LENGTH="2048"; case "$LENGTH" in 2048|3072|4096) ;; *) die "RSA 长度只支持 2048/3072/4096";; esac
       [ -z "$FORMAT" ] && FORMAT="SSH";;
  Ed25519) LENGTH="256"; [ -z "$FORMAT" ] && FORMAT="SSH";;
  ECDSA) [ -z "$LENGTH" ] && LENGTH="P-256"; case "$LENGTH" in P-256|P-384|P-521) ;; *) die "ECDSA 只支持 P-256/P-384/P-521";; esac
       [ -z "$FORMAT" ] && FORMAT="SSH";;
  symmetric) [ -z "$LENGTH" ] && LENGTH="256"; case "$LENGTH" in 128|192|256) ;; *) die "对称长度只支持 128/192/256";; esac
       [ -z "$FORMAT" ] && FORMAT="Base64";;
esac
case "$FORMAT" in SSH|PEM|PKCS#8|JWK|Base64|Hex) ;; *) die "格式不支持: $FORMAT";; esac
if [ "$TYPE" = "symmetric" ]; then
  case "$FORMAT" in Base64|Hex|JWK) ;; *) die "对称密钥格式只支持 Base64 / Hex / JWK";; esac
else
  case "$FORMAT" in SSH|PEM|PKCS#8|JWK) ;; *) die "非对称格式只支持 SSH / PEM / PKCS#8 / JWK";; esac
fi
if [ "$TYPE" != "symmetric" ] && [ "$FORMAT" = "PEM" ] && [ "$TYPE" != "RSA" ]; then
  echo "提示: PEM 格式只对 RSA 有意义, Ed25519/ECDSA 已自动改回 SSH" >&2
  FORMAT="SSH"
fi
valid_name "$NAME" || die "名称必填, 只能用字母、数字、. _ - , 1-64 个字符, 不能含 / 和空格. 例: --name myserver"
[ -z "$COMMENT" ] && COMMENT="${NAME}@$(hostname 2>/dev/null || echo host)-$(date +%Y%m%d)"

# 保存目录: /root/<NAME>/, --out 可覆盖
if [ -z "$OUT_DIR" ]; then
  case "$OUT_ROOT" in "~"|"~"/*) OUT_ROOT="${OUT_ROOT/#\~/$HOME}";; esac
  OUT_DIR="$OUT_ROOT/$NAME"
fi
case "$OUT_DIR" in "~"|"~"/*) OUT_DIR="${OUT_DIR/#\~/$HOME}";; esac

mkdir -p "$OUT_DIR" || die "建不了目录 $OUT_DIR"
chmod 700 "$OUT_DIR" 2>/dev/null || true

PRIV="$OUT_DIR/$NAME"
PUB="$PRIV.pub"
SYM="$OUT_DIR/$NAME.key"
JWK_PRIV="$OUT_DIR/$NAME.jwk.json"
JWK_PUB="$OUT_DIR/$NAME.pub.jwk.json"

# 已存在保护
EXISTING=""
[ -e "$PRIV" ] && EXISTING="$EXISTING $PRIV"
[ -e "$PUB" ] && EXISTING="$EXISTING $PUB"
[ -e "$SYM" ] && EXISTING="$EXISTING $SYM"
[ -e "$JWK_PRIV" ] && EXISTING="$EXISTING $JWK_PRIV"
if [ -n "$EXISTING" ]; then
  if [ "$OVERWRITE" = 1 ]; then
    info "已存在, --yes 直接覆盖:$EXISTING"
  elif [ "$NONINTERACTIVE" = 1 ]; then
    die "已存在:$EXISTING (加 --yes 覆盖, 或换 --name)"
  else
    if [ "$UI" = "whiptail" ] || [ "$UI" = "dialog" ]; then
      whiptail --title "ssh生成器" --yesno "已存在:\n$EXISTING\n覆盖吗?" 10 60 || { echo "已取消, 没动原文件."; exit 0; }
    else
      ask_yesno_text "已存在:$EXISTING 覆盖吗? (y/N)" "N" || { echo "已取消, 没动原文件."; exit 0; }
    fi
  fi
  rm -f "$PRIV" "$PUB" "$SYM" "$JWK_PRIV" "$JWK_PUB"
fi

# ---------- 对称密钥 ----------
if [ "$TYPE" = "symmetric" ]; then
  BYTES=$(( LENGTH / 8 ))
  info "正在生成对称密钥 ${LENGTH} 位, 保存到 $OUT_DIR/"
  case "$FORMAT" in
    Base64) openssl rand -base64 "$BYTES" | tr -d '\n' > "$SYM"; echo "" >> "$SYM";;
    Hex) openssl rand -hex "$BYTES" | tr -d '\n' > "$SYM"; echo "" >> "$SYM";;
    JWK)
      B64=$(openssl rand -base64 "$BYTES" | tr -d '\n' | tr '+/' '-_' | tr -d '=')
      printf '{\n  "kty": "oct",\n  "k": "%s",\n  "alg": "HS%s",\n  "use": "sig"\n}\n' "$B64" "$LENGTH" > "$JWK_PRIV"
      openssl rand -base64 "$BYTES" | tr -d '\n' > "$SYM"; echo "" >> "$SYM"
      ;;
  esac
  chmod 600 "$SYM" "$JWK_PRIV" 2>/dev/null || true
  KEYFILE="$SYM"
  [ "$FORMAT" = "JWK" ] && KEYFILE="$JWK_PRIV"
  RESULT="生成完了, 保存在 $OUT_DIR/
类型: 对称密钥 ${LENGTH} 位  格式: $FORMAT
密钥文件: $KEYFILE  (600, 千万别发给别人)
文件夹: $OUT_DIR"
  if [ "$NONINTERACTIVE" = 0 ] && { [ "$UI" = "whiptail" ] || [ "$UI" = "dialog" ]; }; then
    whiptail --title "生成完成" --msgbox "$RESULT" 14 70 || { echo "========================================"; echo "$RESULT"; echo "========================================"; }
  else
    echo "========================================"; echo "$RESULT"; echo "========================================"
  fi
  echo ""; echo "查看: cat $KEYFILE"; ok "完成."
  exit 0
fi

# ---------- 非对称密钥 ----------
# 先按 OpenSSH 格式无密码生成, 再按格式转换, 这样 JWK 解析和 PEM/PKCS#8 转换都稳
case "$TYPE" in
  RSA) KTYPE="rsa"; KBITS="$LENGTH";;
  Ed25519) KTYPE="ed25519"; KBITS="";;
  ECDSA) KTYPE="ecdsa"; case "$LENGTH" in P-256) KBITS="256";; P-384) KBITS="384";; P-521) KBITS="521";; esac;;
esac
info "正在生成 $TYPE ${LENGTH} 位, 保存到 $OUT_DIR/"
GEN_ARGS=(-t "$KTYPE")
[ -n "$KBITS" ] && GEN_ARGS+=(-b "$KBITS")
GEN_ARGS+=(-C "$COMMENT" -f "$PRIV" -N "" -q)
ssh-keygen "${GEN_ARGS[@]}" || die "ssh-keygen 生成失败"
chmod 600 "$PRIV"; chmod 644 "$PUB"
FP=$(ssh-keygen -lf "$PUB" 2>/dev/null || echo "未知")
PUBKEY=$(cat "$PUB")

# JWK: 在加密码之前转, 转完再按格式处理私钥
JWK_OK=0
if [ "$FORMAT" = "JWK" ]; then
  if has python3; then
    HELPER=$(mktemp /tmp/sshgen-jwk-XXXXXX.py)
    write_jwk_helper "$HELPER"
    if python3 "$HELPER" "$PRIV" "$JWK_PRIV" "$JWK_PUB" 2>/tmp/sshgen-jwk.err; then
      chmod 600 "$JWK_PRIV"; chmod 644 "$JWK_PUB"; JWK_OK=1
    else
      echo "提示: JWK 转换失败 ($(cat /tmp/sshgen-jwk.err 2>/dev/null)), 只保留 SSH 格式, JWK 文件没生成" >&2
      rm -f "$JWK_PRIV" "$JWK_PUB"
    fi
    rm -f "$HELPER" /tmp/sshgen-jwk.err
  else
    echo "提示: 没找到 python3, JWK 转换跳过, 只保留 SSH 格式" >&2
  fi
fi

# 格式转换: PEM / PKCS#8 用 ssh-keygen -p 改格式; SSH / JWK 保持 OpenSSH 私钥
if [ "$FORMAT" = "PEM" ]; then
  ssh-keygen -p -m PEM -f "$PRIV" -N "$PASSPHRASE" -P "" -q || die "转 PEM 失败"
elif [ "$FORMAT" = "PKCS#8" ]; then
  ssh-keygen -p -m PKCS8 -f "$PRIV" -N "$PASSPHRASE" -P "" -q || die "转 PKCS#8 失败"
elif [ -n "$PASSPHRASE" ]; then
  ssh-keygen -p -f "$PRIV" -N "$PASSPHRASE" -P "" -q || die "加密码失败"
fi
chmod 600 "$PRIV"

if [ "$ADD_AUTH" = "yes" ]; then
  AUTH_DIR="/root/.ssh"; mkdir -p "$AUTH_DIR"; chmod 700 "$AUTH_DIR"
  AUTH="$AUTH_DIR/authorized_keys"; touch "$AUTH"; chmod 600 "$AUTH"
  if grep -qxF "$PUBKEY" "$AUTH" 2>/dev/null; then
    info "公钥已在 authorized_keys 里, 没重复加"
  else
    printf "%s\n" "$PUBKEY" >> "$AUTH"; ok "公钥已追加到 $AUTH"
  fi
fi

FILES="私钥: $PRIV  (600, 千万别发给别人)
公钥: $PUB  (644)"
[ "$JWK_OK" = 1 ] && FILES="$FILES
JWK私钥: $JWK_PRIV  (600)
JWK公钥: $JWK_PUB  (644)"
RESULT="生成完了, 保存在 $OUT_DIR/
类型: $TYPE ${LENGTH} 位  格式: $FORMAT
文件夹: $OUT_DIR
$FILES
指纹: $FP
注释: $COMMENT
公钥内容:
$PUBKEY"
if [ "$NONINTERACTIVE" = 0 ] && { [ "$UI" = "whiptail" ] || [ "$UI" = "dialog" ]; }; then
  whiptail --title "生成完成" --msgbox "$RESULT" 20 78 || { echo "========================================"; echo "$RESULT"; echo "========================================"; }
else
  echo "========================================"; echo "$RESULT"; echo "========================================"
fi
echo ""
echo "私钥查看 (本机): cat $PRIV"
echo "公钥查看: cat $PUB"
echo "装到别的服务器: ssh-copy-id -i $PUB 用户名@服务器IP"
echo "PuTTY 要用 .ppk: puttygen $PRIV -o ${PRIV}.ppk"
ok "完成."
