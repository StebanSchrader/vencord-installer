#!/usr/bin/env bash
set -e

# ==============================================================================
# Script de mise à jour / installation de Vencord + plugins (hooks/) pour macOS
# Compatible avec le bash 3.2 livré par macOS.
# VENCORD_SKIP_DEPLOY=1 : s'arrête après le build (pas de déploiement/inject).
# ==============================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

fail() {
    echo -e "\n${RED}ERREUR : $1${NC}"
    exit 1
}

# Evite que pnpm inject demande une confirmation
export CI=true

# 1. Dépendances : node est requis, git et pnpm sont installés s'ils manquent
command -v node &>/dev/null || fail "node n'est pas installé (brew install node, ou https://nodejs.org)."

if ! command -v git &>/dev/null; then
    command -v brew &>/dev/null || fail "git n'est pas installé (brew install git, ou xcode-select --install)."
    echo -e "${CYAN}>> git absent, installation (brew)...${NC}"
    brew install git || fail "L'installation de git a échoué."
fi

if ! command -v pnpm &>/dev/null; then
    echo -e "${CYAN}>> pnpm absent, installation (npm)...${NC}"
    npm install -g pnpm || fail "L'installation de pnpm a échoué, installe-le (brew install pnpm) puis relance le script."
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENCORD_DIR="$SCRIPT_DIR/Vencord"
HOOKS_DIR="$SCRIPT_DIR/hooks"

# 2. Cloner ou mettre à jour Vencord
if [ ! -d "$VENCORD_DIR/.git" ]; then
    echo -e "${CYAN}>> Dossier Vencord absent, clonage...${NC}"
    git clone https://github.com/Vendicated/Vencord.git "$VENCORD_DIR" || fail "git clone a échoué."
else
    echo -e "${CYAN}>> Mise à jour de Vencord (git pull)...${NC}"
    git -C "$VENCORD_DIR" pull || fail "git pull a échoué."
fi

# 3. Met à jour pnpm s'il est plus ancien que la version demandée par Vencord (packageManager)
WANTED_PNPM="$(node -e '
    const pm = require(process.argv[1]).packageManager ?? "";
    process.stdout.write(pm.match(/^pnpm@([^+]+)/)?.[1] ?? "");
' "$VENCORD_DIR/package.json")"
# Lancé depuis un dossier vide : dans un projet (ou sous un package.json parent, ex. ~/package.json),
# pnpm lirait/écrirait le "packageManager" de ce projet au lieu de toucher au pnpm global.
PNPM_TMP="$(mktemp -d)"
CURRENT_PNPM="$(cd "$PNPM_TMP" && pnpm --version 2>/dev/null || true)"
if [ -n "$WANTED_PNPM" ] && [ -n "$CURRENT_PNPM" ] && node -e '
    const [a, b] = process.argv.slice(1);
    process.exit(a.localeCompare(b, undefined, { numeric: true }) < 0 ? 0 : 1);
' "$CURRENT_PNPM" "$WANTED_PNPM"; then
    echo -e "${CYAN}>> Mise à jour de pnpm ($CURRENT_PNPM -> $WANTED_PNPM)...${NC}"
    PNPM_REAL="$(node -e 'process.stdout.write(require("fs").realpathSync(process.argv[1]))' "$(command -v pnpm)")"
    if [[ "$PNPM_REAL" == "$(npm root -g)"/* ]]; then
        npm install -g "pnpm@$WANTED_PNPM"
    else
        (cd "$PNPM_TMP" && pnpm self-update "$WANTED_PNPM")
    fi || echo -e "${YELLOW}>> La mise à jour de pnpm a échoué, on continue avec $CURRENT_PNPM.${NC}"
fi
rmdir "$PNPM_TMP"

cd "$VENCORD_DIR"

# 4. Installation des dépendances Vencord
echo -e "${CYAN}>> pnpm install...${NC}"
pnpm install --frozen-lockfile || fail "pnpm install a échoué."

# 5. Hooks : chaque plugin ajoute son étape dans hooks/ (ordre alphabétique)
echo -e "${CYAN}>> Exécution des hooks...${NC}"
if [ -d "$HOOKS_DIR" ]; then
    for hook in "$HOOKS_DIR"/*; do
        [ -f "$hook" ] || continue
        name="$(basename "$hook")"
        case "$name" in
            *.mjs) echo "   $name"; node "$hook" "$VENCORD_DIR" || fail "le hook $name a échoué." ;;
            *.sh)  echo "   $name"; bash "$hook" "$VENCORD_DIR" || fail "le hook $name a échoué." ;;
            *) ;; # .ps1 (Windows) et autres : ignorés
        esac
    done
fi

# 6. Build de Vencord (génère à la fois les bundles Discord et Vesktop)
echo -e "${CYAN}>> pnpm build...${NC}"
pnpm build || fail "pnpm build a échoué."

if [ "${VENCORD_SKIP_DEPLOY:-}" = "1" ]; then
    echo -e "\n${YELLOW}>> VENCORD_SKIP_DEPLOY=1 : build terminé, déploiement ignoré.${NC}"
    exit 0
fi

APP_SUPPORT="$HOME/Library/Application Support"

# 7. Déploiement pour Vesktop (s'il est installé)
VESKTOP_CONFIG_DIR="$APP_SUPPORT/vesktop"
if [ -d "$VESKTOP_CONFIG_DIR" ]; then
    echo -e "\n${CYAN}>> Déploiement pour Vesktop...${NC}"
    [ -f "$VENCORD_DIR/dist/package.json" ] || echo "{}" > "$VENCORD_DIR/dist/package.json"
    VESKTOP_SESSION_FILES="$VESKTOP_CONFIG_DIR/sessionData/vencordFiles"
    mkdir -p "$VESKTOP_SESSION_FILES"
    for f in vencordDesktopMain.js vencordDesktopPreload.js vencordDesktopRenderer.js vencordDesktopRenderer.css; do
        cp -f "$VENCORD_DIR"/dist/"$f"* "$VESKTOP_SESSION_FILES/" 2>/dev/null || true
    done
    cp -f "$VENCORD_DIR/dist/package.json" "$VESKTOP_SESSION_FILES/"

    STATE_FILE="$VESKTOP_CONFIG_DIR/state.json"
    if [ -f "$STATE_FILE" ]; then
        node -e "
            const fs = require('fs');
            const [file, dist] = process.argv.slice(1);
            try {
                const state = JSON.parse(fs.readFileSync(file, 'utf8'));
                state.vencordDir = dist;
                fs.writeFileSync(file, JSON.stringify(state, null, 4));
            } catch (e) {}
        " "$STATE_FILE" "$VENCORD_DIR/dist"
    fi
    echo -e "${GREEN}✔ Vesktop configuré avec le Vencord personnalisé.${NC}"
fi

# 8. Injection dans Discord (stable, PTB ou Canary, dans /Applications ou ~/Applications)
DISCORD_APP=""
for dir in /Applications "$HOME/Applications"; do
    for name in Discord "Discord PTB" "Discord Canary"; do
        if [ -z "$DISCORD_APP" ] && [ -d "$dir/$name.app" ]; then
            DISCORD_APP="$dir/$name.app"
        fi
    done
done

# Discord ouvert pendant l'inject ne recharge pas les réglages : on le ferme d'abord
for name in Discord "Discord PTB" "Discord Canary"; do
    if pgrep -xq "$name"; then
        osascript -e "quit app \"$name\"" &>/dev/null || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq "$name" || break; sleep 0.5; done
        pkill -x "$name" &>/dev/null || true
        echo -e "${YELLOW}>> $name fermé.${NC}"
    fi
done

INJECT_LOG="$(mktemp -t vencord-inject)"
trap 'rm -f "$INJECT_LOG"' EXIT
if [ -n "$DISCORD_APP" ]; then
    echo -e "${CYAN}>> pnpm inject (installation détectée : $DISCORD_APP)...${NC}"
    set +e
    pnpm inject --location "$DISCORD_APP" 2>&1 | tee "$INJECT_LOG"
    status=${PIPESTATUS[0]}
    set -e
else
    echo -e "${YELLOW}>> pnpm inject (Discord introuvable dans /Applications, inject manuel)...${NC}"
    set +e
    pnpm inject 2>&1 | tee "$INJECT_LOG"
    status=${PIPESTATUS[0]}
    set -e
fi

if [ "$status" -ne 0 ] || grep -q "Something went wrong" "$INJECT_LOG"; then
    if grep -qiE "permission|not permitted|EPERM|EACCES" "$INJECT_LOG"; then
        echo -e "\n${YELLOW}macOS bloque l'accès à Discord. Dans Réglages Système > Confidentialité et sécurité,"
        echo -e "autorise ton terminal dans « Gestion des apps » ET « Accès complet au disque »,"
        echo -e "puis quitte le terminal (Cmd+Q), rouvre-le et relance le script.${NC}"
    fi
    fail "pnpm inject a échoué."
fi

echo -e "\n${GREEN}C'est tout bon. Relance Discord pour charger Vencord.${NC}"
