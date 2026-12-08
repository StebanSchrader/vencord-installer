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

# 8. Injection dans Discord (stable, PTB, Canary).
# On ne touche pas à Discord.app : depuis le lanceur de Discord (0.0.424+), modifier son app.asar casse
# la signature et macOS refuse de l'ouvrir. On charge Vencord depuis le module discord_desktop_core,
# qui vit hors de l'app signée (~/Library/Application Support/discord/app-x.y.z/modules).
APP_NAMES=("Discord" "Discord PTB" "Discord Canary")
DATA_NAMES=("discord" "discordptb" "discordcanary")

# Discord ouvert pendant l'injection ne recharge pas Vencord : on le ferme d'abord
RUNNING=()
for name in "${APP_NAMES[@]}"; do
    if pgrep -xq "$name"; then
        osascript -e "quit app \"$name\"" &>/dev/null || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq "$name" || break; sleep 0.5; done
        pkill -x "$name" &>/dev/null || true
        RUNNING+=("$name")
        echo -e "${YELLOW}>> $name fermé.${NC}"
    fi
done

echo -e "${CYAN}>> Injection de Vencord dans Discord...${NC}"
DATA_DIRS=()
for d in "${DATA_NAMES[@]}"; do DATA_DIRS+=("$APP_SUPPORT/$d"); done
set +e
node - "$VENCORD_DIR/dist/patcher.js" "${DATA_DIRS[@]}" <<'EOF'
const fs = require("fs");
const path = require("path");
const [patcher, ...dataDirs] = process.argv.slice(2);

// Remplace l'index.js du module (à l'origine : module.exports = require('./core.asar');)
const shim = `// vencord-installer: load Vencord before Discord's core (keeps Discord.app's signature intact)
try {
    const path = require("path");
    const m = require.main;
    const [filename, dir] = [m.filename, m.path];
    // The Vencord patcher locates Discord's app.asar from require.main: point it at <Resources>/vencord/index.js
    m.filename = path.join(path.dirname(dir), "vencord", "index.js");
    m.path = path.dirname(m.filename);
    try { require(${JSON.stringify(patcher)}); }
    finally { m.filename = filename; m.path = dir; }
} catch (e) { console.error("[Vencord] failed to load:", e); }
module.exports = require('./core.asar');
`;

const dirs = p => fs.readdirSync(p, { withFileTypes: true }).filter(e => e.isDirectory()).map(e => path.join(p, e.name));
let patched = 0;
try {
    for (const data of dataDirs) {
        if (!fs.existsSync(data)) continue;
        // app-0.0.424/ (lanceur) ou 0.0.423/ (ancienne installation)
        for (const host of dirs(data).filter(p => /^(app-)?\d+\.\d+\.\d+$/.test(path.basename(p)))) {
            const modules = path.join(host, "modules");
            if (!fs.existsSync(modules)) continue;
            for (const mod of dirs(modules).filter(p => /^discord_desktop_core(-\d+)?$/.test(path.basename(p)))) {
                const core = [path.join(mod, "discord_desktop_core"), mod].find(p => fs.existsSync(path.join(p, "core.asar")));
                if (!core) continue;
                fs.writeFileSync(path.join(core, "index.js"), shim);
                console.log(`   ${core}`);
                patched++;
            }
        }
    }
} catch (e) {
    console.error(e.message);
    process.exit(e.code === "EPERM" || e.code === "EACCES" ? 2 : 1);
}
if (!patched) { console.error("Aucune installation de Discord trouvée (lance Discord une fois, puis relance le script)."); process.exit(3); }
EOF
status=$?
set -e

case "$status" in
    0) ;;
    2) fail "macOS bloque l'accès aux données de Discord. Relance le script et clique sur « Autoriser » si macOS le demande
   (sinon : Réglages Système > Confidentialité et sécurité > Accès complet au disque > active ton terminal)." ;;
    3) fail "Discord n'est pas installé ou n'a jamais été lancé." ;;
    *) fail "l'injection dans Discord a échoué." ;;
esac

# Relance les Discord qui étaient ouverts
for name in "${RUNNING[@]}"; do open -a "$name" &>/dev/null || true; done

if [ ${#RUNNING[@]} -gt 0 ]; then
    echo -e "\n${GREEN}C'est tout bon. Discord a été relancé avec Vencord.${NC}"
else
    echo -e "\n${GREEN}C'est tout bon. Vencord sera chargé au prochain lancement de Discord.${NC}"
fi
echo -e "${CYAN}Après une mise à jour de Discord, relance ce script pour réinjecter Vencord.${NC}"
