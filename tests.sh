#!/bin/bash
# Recette du projet, sans toucher à la vraie configuration : la barre sur des
# entrées types, puis install.sh / uninstall.sh dans un bac à sable (HOME,
# CLAUDE_CONFIG_DIR et XDG_DATA_HOME dans un dossier temporaire, exportés pour
# toute la recette : releves.sh, lancé en arrière-plan par le lanceur, ne lit
# jamais le vrai jeton de connexion). Un faux rtk et un faux curl passent
# devant les vrais dans le PATH : aucune requête réseau ; ils comptent leurs
# appels dans $SB/rtk.appels et $SB/curl.appels, et rendent ce que la
# recette a mis dans $SB/rtk.sortie, $SB/curl.reponse (codes : .code).
# Une boucle dans un cas passe par ( … ) : un exit dans l'eval de t
# arrêterait toute la recette au lieu de compter un KO.
# COLUMNS (largeur du terminal, qui fait replier la barre) et CDPATH sont
# retirées de l'environnement : seuls les cas qui les essaient les donnent.
# Usage : ./tests.sh   (code 0 si tout passe)

# Faux positifs : cas entre apostrophes, évalués par t (SC2016, SC2034),
# fonctions appelées par ces cas (SC2119, SC2120, SC2317, SC2329), noms de
# sauvegardes sans caractère spécial (SC2012), script écrit tel quel (SC2028).
# shellcheck disable=SC2012,SC2016,SC2028,SC2034,SC2119,SC2120,SC2317,SC2329
set -u
unset COLUMNS CDPATH
cd -- "$(dirname -- "${BASH_SOURCE[0]}")" || exit 1
SB=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; attendre_releves; rm -rf -- "$SB"' EXIT; mkdir -p "$SB/conf"
export HOME="$SB/home" CLAUDE_CONFIG_DIR="$SB/conf" XDG_DATA_HOME="$SB/data"
run(){ env HOME="$SB/home" CLAUDE_CONFIG_DIR="$SB/conf" XDG_DATA_HOME="$SB/data" "$@"; }
S="$SB/conf/settings.json"; P="$SB/data/barre-etat-claude/statusline-precedente.json"
ok=0; ko=0; t(){ if eval "$2"; then echo "OK  $1"; ok=$((ok+1)); else echo "KO  $1"; ko=$((ko+1)); fi; }
nbak(){ ls "$SB"/conf/settings.json.bak-* 2>/dev/null | wc -l; }
barre(){ ./barre-etat.jq "$@" | sed 's/\x1b\[[0-9;]*m//g'; }
maintenant=$(date +%s)
mkdir -p "$SB/bin"
for faux in rtk curl; do
	{ printf '#!/bin/sh\nf=%s\n' "'$SB/$faux'"
	  case $faux in curl) echo 'printf "%s\n" "$@" >"$f.args"; cat >"$f.stdin"; p=$f.reponse' ;; rtk) echo 'p=$f.sortie' ;; esac
	  echo 'echo x >>"$f.appels"; [ ! -f "$f.pause" ] || sleep "$(cat "$f.pause")"; [ ! -f "$p" ] || cat "$p"; exit "$(cat "$f.code" 2>/dev/null || echo 0)"'
	} >"$SB/bin/$faux"; chmod 755 "$SB/bin/$faux"
done
export PATH="$SB/bin:$PATH"
appels(){ cat "$SB/${1:-rtk}.appels" 2>/dev/null | wc -l; }
# Relevé lancé en arrière-plan par le lanceur : attendu (verrou retiré).
attendre_releves(){ local i; for i in $(seq 50); do [ -e "$SB/data/barre-etat-claude/releves.verrou" ] || return 0; sleep 0.1; done; }

# Barre
t "barre : entrée vide → ligne vide" '[ -z "$(barre <<<"{}")" ]'
complet='{"workspace":{"project_dir":"/x/projet/"},"model":{"display_name":"Opus 5.5"},"effort":{"level":"high"},
  "context_window":{"used_percentage":5,"context_window_size":1000000,"total_input_tokens":48966},
  "rate_limits":{"five_hour":{"used_percentage":11,"resets_at":'$((maintenant + 7200))'},
                 "seven_day":{"used_percentage":81,"resets_at":'$((maintenant + 300000))'}},
  "cost":{"total_cost_usd":0.5034}}'
t "barre : tous les segments, sans le coût" '[[ "$(barre <<<"$complet")" =~ ^projet\ \|\ Opus\ 5\.5\ \|\ high\ \|\ █░{9}\ 49k\ /\ 1M\ 5%\ \|\ 5h\ ██░{8}\ 11%\ →\ [0-9]{2}:[0-9]{2}\ \|\ 7j\ █{9}░\ 81%\ →\ .+\ [0-9]{2}:[0-9]{2}$ ]]'
t "barre : rouge à 81 %" 'barre_brute=$(./barre-etat.jq <<<"$complet"); [[ "$barre_brute" == *$'"'"'\e[31m81%'"'"'* ]]'
t "barre : repli sur current_usage" '[ "$(barre <<<"{\"context_window\":{\"used_percentage\":23,\"context_window_size\":200000,\"current_usage\":{\"input_tokens\":10,\"cache_creation_input_tokens\":1000,\"cache_read_input_tokens\":45000}}}")" = "███░░░░░░░ 46k / 200k 23%" ]'
t "barre : quota passé son heure → 0 % sans heure" '[ "$(barre <<<"{\"rate_limits\":{\"five_hour\":{\"used_percentage\":64,\"resets_at\":$((maintenant - 5))}}}")" = "5h ░░░░░░░░░░ 0%" ]'
t "barre : coût de la session → rien" '[ -z "$(barre <<<"{\"cost\":{\"total_cost_usd\":1.999}}")" ]'
t "barre : fast mode actif, en cyan" '[ "$(./barre-etat.jq <<<"{\"fast_mode\":true}")" = $'"'"'\e[36mfast\e[0m'"'"' ]'
t "barre : fast mode inactif → rien" '[ -z "$(barre <<<"{\"fast_mode\":false}")" ]'
cache(){ printf '{"prompt_cache":{"caching_observed":%s,"warm":%s,"expires_at":%s,"recache_tokens_if_cold":%s}}' "$@"; }
t "barre : cache chaud → heure d expiration, en vert" '[[ "$(./barre-etat.jq <<<"$(cache true true $((maintenant + 3600)) 338000)")" =~ ^$'"'"'\e[32mcache\e[0m → '"'"'[0-9]{2}:[0-9]{2}$ ]]'
t "barre : cache froid → tokens à réécrire" '[ "$(barre <<<"$(cache true false null 337959)")" = "cache froid, 338k à réécrire" ]'
t "barre : cache passé son expiration → froid" '[ "$(barre <<<"$(cache true true $((maintenant - 5)) 49000)")" = "cache froid, 49k à réécrire" ]'
t "barre : cache froid, reconstruction attendue → sans compte" '[ "$(barre <<<"$(cache true false null null)")" = "cache froid" ]'
t "barre : cache jamais utilisé → rien" '[ -z "$(barre <<<"$(cache false false null 0)")" ]'
t "barre : ordre fast puis cache" '[ "$(barre <<<"{\"model\":{\"display_name\":\"M\"},\"fast_mode\":true,\"context_window\":{\"used_percentage\":5,\"context_window_size\":1000000},\"prompt_cache\":{\"caching_observed\":true,\"warm\":false,\"recache_tokens_if_cold\":1000}}")" = "M | fast | █░░░░░░░░░ 50k / 1M 5% | cache froid, 1k à réécrire" ]'
t "barre : modèle objet ou tableau, effort objet → leurs segments disparaissent, pas la barre" '[ "$(barre <<<"{\"model\":{\"display_name\":{\"a\":1}},\"effort\":{\"level\":\"high\"}}")" = high ] && [ "$(barre <<<"{\"model\":{\"display_name\":[\"Opus\"]},\"effort\":{\"level\":{\"a\":1}},\"fast_mode\":true}")" = fast ]'
t "barre : modèle et effort vides → pas de segment vide" '[ "$(barre <<<"{\"model\":{\"display_name\":\"\"},\"effort\":{\"level\":\"\"},\"fast_mode\":true}")" = fast ]'
nl=$'\n'
bilan51='{"summary":{"total_commands":51,"total_input":79470,"total_output":7470,"total_saved":72000}}'
t "barre : bilan de RTK sans heure de relevé (lanceur d une version précédente) → ignoré : pas de segment, quotas sur la dernière ligne" '[ "$(./barre-etat.jq --arg rtk "$bilan51" <<<"{\"model\":{\"display_name\":\"M\"}}")" = M ] && [ "$(./barre-etat.jq --rawfile partage /dev/null --rawfile bilan_rtk /dev/null <<<"{\"model\":{\"display_name\":\"M\"}}")" = "M${nl}null" ]'
t "barre : JSON invalide → code non nul" '! ./barre-etat.jq <<<"pas du json" >/dev/null 2>&1'
t "barre : 999 600 tokens → 1M, pas 1000k" '[ "$(barre <<<"{\"context_window\":{\"used_percentage\":100,\"context_window_size\":1000000,\"total_input_tokens\":999600}}")" = "██████████ 1M / 1M 100%" ]'
t "barre : 999,6 tokens → 1k, pas 1000" '[ "$(barre <<<"{\"context_window\":{\"used_percentage\":0,\"context_window_size\":200000,\"total_input_tokens\":999.6}}")" = "░░░░░░░░░░ 1k / 200k 0%" ]'
# Depuis Claude Code 2.1.336, used_percentage se rapporte à la fenêtre
# d'auto-compactage, absente de l'entrée. Avant : « 200k / 1M 50% ». Couples
# relevés sur Claude Code 2.1.358 (fenêtres de 400k, 500k, relevée, 1M).
ctx(){ barre <<<"{\"context_window\":{\"used_percentage\":$1,\"context_window_size\":1000000,\"total_input_tokens\":$2}}"; }
t "barre : pourcentage d une fenêtre d auto-compactage plus petite que celle du modèle → sa taille, comme /context" '[ "$(ctx 50 200010)" = "█████░░░░░ 200k / 400k 50%" ] && [ "$(ctx 90 361010)" = "█████████░ 361k / 400k 90%" ] && [ "$(ctx 5 20010)" = "█░░░░░░░░░ 20k / 400k 5%" ] && [ "$(ctx 40 200000)" = "████░░░░░░ 200k / 500k 40%" ] && [ "$(ctx 46 200010)" = "█████░░░░░ 200k / 435k 46%" ]'
t "barre : auto-compactage à la taille du modèle → celle-ci, contexte vide ou plein compris" '[ "$(ctx 20 200010)" = "██░░░░░░░░ 200k / 1M 20%" ] && [ "$(ctx 0 1000)" = "░░░░░░░░░░ 1k / 1M 0%" ] && [ "$(ctx 100 1020000)" = "██████████ 1M / 1M 100%" ]'
t "barre : 100 % d une fenêtre d auto-compactage (plafonné, taille inconnue) → tokens sans taille" '[ "$(ctx 100 420000)" = "██████████ 420k 100%" ]'
t "barre : projet suivi de plusieurs /" '[ "$(barre <<<"{\"workspace\":{\"project_dir\":\"/x/projet//\"}}")" = projet ]'
t "barre : champ d un type inattendu → seul son segment disparaît" '[ "$(barre <<<"{\"workspace\":\"x\",\"model\":\"Opus\",\"effort\":{\"level\":\"high\"},\"rate_limits\":[1],\"fast_mode\":true}")" = "high | fast" ]'
t "barre : niveau d effort seul, sans le mot effort" '(for n in low medium high xhigh max; do [ "$(barre <<<"{\"model\":{\"display_name\":\"Opus 5.5\"},\"effort\":{\"level\":\"$n\"}}")" = "Opus 5.5 | $n" ] || exit 1; done)'
# Repli : lignes d'au plus COLUMNS - 4 colonnes (marge du pied de page de Claude Code)
une=$(./barre-etat.jq <<<"$complet")
large(){ sed 's/\x1b\[[0-9;]*m//g' | awk -v w="$1" 'length($0) > w { k = 1 } END { exit k }'; }
# « 80\n » passait la regex ^[0-9]+$ (le $ admet un saut de ligne final),
# puis tonumber échouait : barre entière vide.
illisibles=("" abc nan 0 -5 1.5 " 80" "80 " $'80\n' $'\n' $'80\r' ٨٠ 0x50 1e3 +80)
t "repli : COLUMNS absente, vide ou illisible → une seule ligne, inchangée, code 0" '(for c in "${illisibles[@]}"; do o=$(COLUMNS=$c ./barre-etat.jq <<<"$complet") && [ "$o" = "$une" ] || exit 1; done) && (unset COLUMNS; [ "$(./barre-etat.jq <<<"$complet")" = "$une" ])'
grand=$(printf '9%.0s' {1..400})
t "repli : barre plus courte que la largeur (500, 400 chiffres) → la même ligne" '[ "$(COLUMNS=500 ./barre-etat.jq <<<"$complet")" = "$une" ] && [ "$(COLUMNS=$grand ./barre-etat.jq <<<"$complet")" = "$une" ]'
t "repli : COLUMNS=60 → lignes d au plus 56 colonnes, segments entiers, rien de perdu" 'o=$(COLUMNS=60 ./barre-etat.jq <<<"$complet"); [ $(wc -l <<<"$o") -gt 1 ] && large 56 <<<"$o" && [ "$(sed -z "s/\n/ | /g; s/ | $//" <<<"$o")" = "$une" ]'
long=un-nom-de-projet-vraiment-tres-long-qui-ne-tient-pas-sur-une-seule-ligne-du-terminal
t "repli : nom de projet plus large qu une ligne → coupé tous les 40 caractères, suite après lui" 'o=$(COLUMNS=44 barre <<<"{\"workspace\":{\"project_dir\":\"/x/$long\"},\"model\":{\"display_name\":\"Opus 5.5\"}}"); [ "$o" = "${long:0:40}"$'"'"'\n'"'"'"${long:40:40}"$'"'"'\n'"'"'"${long:80} | Opus 5.5" ]'
t "repli : segment plus large qu une ligne → coupé aux espaces, couleur refermée puis rouverte" 'o=$(COLUMNS=14 ./barre-etat.jq <<<"$(cache true false null 337959)"); [ "$o" = $'"'"'\e[33mcache\e[0m\n\e[33mfroid\e[0m,\n338k à\nréécrire'"'"' ]'
t "repli : mot coupé dans une couleur → refermée puis rouverte, séquences entières" 'o=$(COLUMNS=9 ./barre-etat.jq <<<"{\"context_window\":{\"used_percentage\":5,\"context_window_size\":1000000,\"total_input_tokens\":48966}}"); [ "$o" = $'"'"'\e[32m█\e[0m\e[90m░░░░\e[0m\n\e[90m░░░░░\e[0m\n49k /\n1M \e[32m5%\e[0m'"'"' ]'
t "repli : terminal plus étroit que la marge → un caractère par ligne, sans boucle" '[ "$(COLUMNS=3 barre <<<"{\"model\":{\"display_name\":\"abc\"}}")" = "a"$'"'"'\n'"'"'"b"$'"'"'\n'"'"'"c" ]'

# Installeur et désinstalleur
# A
run ./install.sh >/dev/null 2>&1
t "A sans settings.json : créé en 600" '[ "$(stat -c %a "$S")" = 600 ] && [ "$(jq -r .statusLine.refreshInterval "$S")" = 1 ]'
t "A pas de sauvegarde" '[ $(nbak) = 0 ]'
run ./uninstall.sh >/dev/null 2>&1
t "A désinstallé : {} et dossier supprimé" '[ "$(jq -c . "$S")" = "{}" ] && [ ! -e "$SB/data/barre-etat-claude" ]'
# B
rm -f "$SB"/conf/*; jq '{hooks:{a:1},model:"x",statusLine:{type:"command",command:"/home/u/.local/bin/batmonitor-statusline"}}' -n > "$S"; chmod 600 "$S"; cp "$S" "$SB/orig.json"
run ./install.sh >/dev/null 2>&1
t "B précédente = batmonitor" '[ "$(jq -r .command "$P")" = /home/u/.local/bin/batmonitor-statusline ]'
t "B une sauvegarde" '[ $(nbak) = 1 ]'
m1=$(stat -c %Y.%i "$S"); run ./install.sh > "$SB/out" 2>&1
t "B réinstallation identique : ni sauvegarde ni réécriture" '[ $(nbak) = 1 ] && [ "$(stat -c %Y.%i "$S")" = "$m1" ] && grep -q "déjà à jour" "$SB/out"'
run ./install.sh --rafraichissement 0 >/dev/null 2>&1
t "B --rafraichissement 0 : clé retirée, 2e sauvegarde" '[ "$(jq -c ".statusLine|has(\"refreshInterval\")" "$S")" = false ] && [ $(nbak) = 2 ]'
t "B première sauvegarde = original (pas écrasée)" 'cmp -s "$SB/orig.json" "$(ls "$SB"/conf/settings.json.bak-* | sort | head -1)"'
t "B précédente toujours batmonitor" '[ "$(jq -r .command "$P")" = /home/u/.local/bin/batmonitor-statusline ]'
t "B reste inchangé" 'cmp -s <(jq "del(.statusLine)" "$SB/orig.json") <(jq "del(.statusLine)" "$S")'
run ./uninstall.sh >/dev/null 2>&1
t "B désinstallé : identique à l original" 'cmp -s "$SB/orig.json" "$S" && [ "$(stat -c %a "$S")" = 600 ]'
# C
rm -f "$SB"/conf/settings.json.bak-*; jq '.statusLine={type:"command",command:"/home/u/Documents/Claude/barre-etat-claude/barre-etat.sh",refreshInterval:1}' "$SB/orig.json" > "$S"
run ./install.sh >/dev/null 2>&1
t "C ancien barre-etat.sh pas gardé comme précédente" '[ ! -e "$P" ]'
run ./uninstall.sh >/dev/null 2>&1
t "C désinstallé : bloc retiré" '[ "$(jq -c .statusLine "$S")" = null ]'
# D
run ./install.sh >/dev/null 2>&1; jq '.statusLine={type:"command",command:"autre"}' "$S" > "$S.t" && mv "$S.t" "$S"
run ./uninstall.sh >/dev/null 2>&1
t "D statusLine étrangère laissée" '[ "$(jq -r .statusLine.command "$S")" = autre ] && [ ! -e "$SB/data/barre-etat-claude" ]'
# E
echo '{"a":' > "$S"; cp "$S" "$SB/inv"; run ./install.sh >/dev/null 2>&1; c=$?
t "E JSON invalide : refus, fichier intact, rien installé" '[ $c = 1 ] && cmp -s "$S" "$SB/inv" && [ ! -e "$SB/data/barre-etat-claude" ]'
rm -f "$SB"/conf/settings.json.bak-*; echo '{"a":1} {"b":2}' > "$S"; cp "$S" "$SB/inv"; run ./install.sh >/dev/null 2>&1; c=$?
t "E deux valeurs JSON : refus, fichier intact, rien installé" '[ $c = 1 ] && cmp -s "$S" "$SB/inv" && [ ! -e "$SB/data/barre-etat-claude" ] && [ $(nbak) = 0 ]'
rm -f "$S"; run ./install.sh >/dev/null 2>&1; echo '{"b":2}' >> "$S"; cp "$S" "$SB/inv"; run ./uninstall.sh >/dev/null 2>&1; c=$?
t "E désinstallation sur deux valeurs : refus, fichier intact, barre gardée" '[ $c = 1 ] && cmp -s "$S" "$SB/inv" && [ -x "$SB/data/barre-etat-claude/barre-etat.sh" ] && [ $(nbak) = 0 ]'
rm -rf "$SB/data"
# F
run ./install.sh --rafraichissement abc >/dev/null 2>&1; c1=$?; run ./install.sh --x >/dev/null 2>&1; c2=$?; run ./uninstall.sh --x >/dev/null 2>&1; c3=$?
t "F options invalides : code 2" '[ $c1$c2$c3 = 222 ]'
# G
rm -f "$S"; cp "$SB/orig.json" "$SB/dotfile.json"; ln -s "$SB/dotfile.json" "$S"
run ./install.sh >/dev/null 2>&1
t "G lien symbolique conservé, cible modifiée" '[ -L "$S" ] && jq -e ".statusLine.command|test(\"barre-etat.sh$\")" "$SB/dotfile.json" >/dev/null'
run ./uninstall.sh >/dev/null 2>&1
t "G cible restaurée" '[ -L "$S" ] && cmp -s "$SB/orig.json" "$SB/dotfile.json"'
# H
rm -f "$S"; cp "$SB/orig.json" "$S"
env HOME="$SB/home" CLAUDE_CONFIG_DIR="$SB/conf" XDG_DATA_HOME="$SB/da ta" ./install.sh >/dev/null 2>&1
c=$(jq -r .statusLine.command "$S")
t "H chemin avec espace : commande citée et exécutable par sh -c" '[ "$(sh -c "$c" <<<"{\"model\":{\"display_name\":\"ok\"}}")" = ok ]'
env HOME="$SB/home" CLAUDE_CONFIG_DIR="$SB/conf" XDG_DATA_HOME="$SB/da ta" ./uninstall.sh >/dev/null 2>&1
t "H restauré" 'cmp -s "$SB/orig.json" "$S"'
# I
rm -f "$S"; mkdir -p "$SB/dots"; ln -s "$SB/dots/settings.json" "$S"
run ./install.sh >/dev/null 2>&1
t "I lien symbolique cassé : lien gardé, cible créée en 600" '[ -L "$S" ] && [ "$(stat -c %a "$SB/dots/settings.json")" = 600 ] && jq -e ".statusLine.command|test(\"barre-etat.sh$\")" "$SB/dots/settings.json" >/dev/null'
run ./uninstall.sh >/dev/null 2>&1
t "I désinstallé : lien gardé, cible {}" '[ -L "$S" ] && [ "$(jq -c . "$SB/dots/settings.json")" = "{}" ]'
# J
rm -f "$S"; jq -n '{statusLine:{type:"command",command:"/home/u/autre",padding:0,hideVimModeIndicator:true}}' > "$S"; cp "$S" "$SB/j.json"
run ./install.sh >/dev/null 2>&1
t "J padding et hideVimModeIndicator gardés" '[ "$(jq -c "[.statusLine.padding, .statusLine.hideVimModeIndicator]" "$S")" = "[0,true]" ]'
jq '.statusLine.padding = 2' "$S" > "$S.t" && mv "$S.t" "$S"
run ./install.sh --rafraichissement 5 >/dev/null 2>&1
t "J réinstallation : padding modifié gardé, intervalle mis à jour" '[ "$(jq -c "[.statusLine.padding, .statusLine.refreshInterval]" "$S")" = "[2,5]" ]'
run ./uninstall.sh >/dev/null 2>&1
t "J désinstallé : statusLine d origine rétablie" 'cmp -s "$SB/j.json" "$S"'
# K
rm -f "$S"; cp "$SB/orig.json" "$S"; mkdir -p "$SB/w"
(cd "$SB/w" && env HOME="$SB/home" CLAUDE_CONFIG_DIR="$SB/conf" XDG_DATA_HOME=rel "$OLDPWD/install.sh" >/dev/null 2>&1)
t "K XDG_DATA_HOME relatif ignoré : commande absolue dans ~/.local/share" '[ "$(jq -r .statusLine.command "$S")" = "$SB/home/.local/share/barre-etat-claude/barre-etat.sh" ] && [ ! -e "$SB/w/rel" ]'
(cd "$SB/w" && env HOME="$SB/home" CLAUDE_CONFIG_DIR="$SB/conf" XDG_DATA_HOME=rel "$OLDPWD/uninstall.sh" >/dev/null 2>&1)
t "K désinstallé : même dossier retrouvé et supprimé" 'cmp -s "$SB/orig.json" "$S" && [ ! -e "$SB/home/.local/share/barre-etat-claude" ]'
# L
run ./install.sh >/dev/null 2>&1; echo '{} {}' > "$P"
run ./uninstall.sh >/dev/null 2>&1; c=$?
t "L précédente à deux valeurs : bloc retiré, reste intact" '[ $c = 0 ] && cmp -s <(jq "del(.statusLine)" "$SB/orig.json") "$S" && [ ! -e "$SB/data/barre-etat-claude" ]'
# M : quotas partagés entre sessions, par le lanceur installé
run ./install.sh >/dev/null 2>&1
L="$SB/data/barre-etat-claude/barre-etat.sh"; Q="$SB/data/barre-etat-claude/quotas.json"
r5=$((maintenant + 7200)); r7=$((maintenant + 300000)); ms=$((maintenant * 1000))
# q 5h r5 7j r7 [total_duration_ms] : entrée d'une session, sur une ligne.
q(){ local c=; [ -z "${5-}" ] || c=",\"cost\":{\"total_duration_ms\":$5}"
	printf '{"rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s},"seven_day":{"used_percentage":%s,"resets_at":%s}}%s}' "$1" "$2" "$3" "$4" "$c"; }
# Parent des lanceurs, nommé comme Claude Code (comm « claude ») : le lanceur
# ne prend pas le PID d'un shell. Lance une fois le lanceur ; avec --session,
# en boucle, une entrée par ligne, chaque sortie suivie de \0, du code, \0.
mkdir -p "$SB/claude"; cat >"$SB/claude/claude" <<'PARENT'
#!/bin/bash
if [ "${2-}" = --session ]; then
	while IFS= read -r e; do "$1" <<<"$e" 2>/dev/null; printf '\0%s\0' "$?"; done
else
	"$1"; exit
fi
PARENT
chmod 755 "$SB/claude/claude"
lance(){ "$SB/claude/claude" "$L" | sed 's/\x1b\[[0-9;]*m//g'; }   # un processus parent neuf à chaque appel
pcs(){ grep -o '[0-9.]*%' | tr '\n' ' '; }
pc(){ lance | pcs; }
lu(){ jq -c '[.five_hour.used_percentage, .five_hour.resets_at, .seven_day.used_percentage]' "$Q"; }
ino(){ stat -c %i "$Q"; }
# Sessions simulées : chacune est un processus durable, ce parent en boucle
# en arrière-plan, qui lance le lanceur à la demande par deux tubes nommés.
# Son PID est le PPID du lanceur, comme celui de Claude Code.
declare -A fe fs pid
session(){ local f; mkfifo "$SB/s.$1.e" "$SB/s.$1.s"
	"$SB/claude/claude" "$L" --session <"$SB/s.$1.e" >"$SB/s.$1.s" &
	pid[$1]=$!; exec {f}>"$SB/s.$1.e"; fe[$1]=$f; exec {f}<"$SB/s.$1.s"; fs[$1]=$f; }
dans(){ local o c; printf '%s\n' "$2" >&"${fe[$1]}"; IFS= read -r -t 10 -d '' o <&"${fs[$1]}"; IFS= read -r -t 10 -d '' c <&"${fs[$1]}"
	printf '%s\n' "${o%$'\n'}" | sed 's/\x1b\[[0-9;]*m//g'; return "$c"; }
sp(){ dans "$@" | pcs; }
t "M lanceur sur {} : ligne vide, rien enregistré" '[ -z "$(lance <<<"{}")" ] && [ ! -e "$Q" ]'
t "M partage vide : même barre que barre-etat.jq seul" '[ "$("$L" <<<"$complet")" = "$(./barre-etat.jq <<<"$complet")" ]'
t "M COLUMNS=60 : même repli que barre-etat.jq seul, quotas lus sur la dernière ligne" 'o=$(COLUMNS=60 "$L" <<<"$complet"); [ $(wc -l <<<"$o") -gt 1 ] && [ "$o" = "$(COLUMNS=60 ./barre-etat.jq <<<"$complet")" ] && [ "$(lu)" = "[11,$r5,81]" ]'
rm -f "$Q"; session A; session B
t "M première session : ses quotas, enregistrés avec le relevé de son processus (PPID du lanceur)" '[ "$(sp A "$(q 40 $r5 20 $r7)")" = "40% 20% " ] && [ "$(lu)" = "[40,$r5,20]" ] && [ "$(jq -c "[.processus[].pid]" "$Q")" = "[\"${pid[A]}\"]" ]'
t "M session en retard, relevée pour la première fois sans âge connu : lecture partagée, la plus haute" '[ "$(sp B "$(q 30 $r5 15 $r7)")" = "40% 20% " ] && [ "$(lu)" = "[40,$r5,20]" ] && [ "$(jq ".processus | length" "$Q")" = 2 ]'
t "M passages suivants inchangés : fichier non réécrit" 'i=$(ino); sp A "$(q 40 $r5 20 $r7)" >/dev/null && sp B "$(q 30 $r5 15 $r7)" >/dev/null && sp A "$(q 40 $r5 20 $r7)" >/dev/null && [ "$(ino)" = "$i" ]'
t "M session plus récente : sa lecture, enregistrée" '[ "$(sp A "$(q 45.5 $r5 60 $r7)")" = "46% 60% " ] && [ "$(lu)" = "[45.5,$r5,60]" ]'
# Reset de limite (Claude Code 2.1.332) : l'usage baisse, l'heure de remise à
# zéro ne bouge pas. Avant : la plus haute restait jusqu'à la fin de la fenêtre.
t "M reset partiel (Fable : quelques points rendus) : baisse affichée et partagée" '[ "$(sp A "$(q 45.5 $r5 52 $r7)")" = "46% 52% " ] && [ "$(lu)" = "[45.5,$r5,52]" ]'
t "M reset de la limite 7j, même heure de remise à zéro : 3 % affiché et partagé" '[ "$(sp A "$(q 45.5 $r5 3 $r7)")" = "46% 3% " ] && [ "$(lu)" = "[45.5,$r5,3]" ]'
t "M session restée à 15 % : affiche 3 %, ne fait pas remonter le partage, passages alternés sans réécriture" 'i=$(ino); [ "$(sp B "$(q 30 $r5 15 $r7)")" = "46% 3% " ] && [ "$(sp A "$(q 45.5 $r5 3 $r7)")" = "46% 3% " ] && [ "$(sp B "$(q 30 $r5 15 $r7)")" = "46% 3% " ] && [ "$(ino)" = "$i" ] && [ "$(lu)" = "[45.5,$r5,3]" ]'
t "M reset du 5h, même heure de remise à zéro : 2 % partout" '[ "$(sp A "$(q 2 $r5 3 $r7)")" = "2% 3% " ] && [ "$(sp B "$(q 30 $r5 15 $r7)")" = "2% 3% " ]'
t "M session en retard qui reçoit enfin une réponse : sa lecture, changée, l emporte" '[ "$(sp B "$(q 2.4 $r5 3.1 $r7)")" = "2% 3% " ] && [ "$(lu)" = "[2.4,$r5,3.1]" ] && [ "$(sp A "$(q 2 $r5 3 $r7)")" = "2% 3% " ] && [ "$(lu)" = "[2.4,$r5,3.1]" ]'
t "M nouvelle fenêtre 5h : remplace la précédente" '[ "$(sp B "$(q 1 $((r5 + 18000)) 3.1 $r7)")" = "1% 3% " ] && [ "$(lu)" = "[1,$((r5 + 18000)),3.1]" ]'
t "M session sans 5h (fenêtre close) : 5h repris du partage, relevé réduit au 7j" '[ "$(sp A "{\"rate_limits\":{\"seven_day\":{\"used_percentage\":3.2,\"resets_at\":$r7}}}")" = "1% 3% " ] && [ "$(jq -c ".processus[] | select(.pid == \"${pid[A]}\") | keys" "$Q")" = "[\"pid\",\"seven_day\"]" ]'
kill "${pid[@]}" 2>/dev/null; wait 2>/dev/null
rm -f "$Q"; session E; session F
sp E "$(q 45.5 $r5 20 $r7)" >/dev/null; sp F "$(q 45.5 $((r5 + 600)) 20 $((r7 + 1)))" >/dev/null
t "M égalité, remises à zéro proches : même lecture retenue, plus réécrite" 'i=$(ino); sp E "$(q 45.5 $r5 20 $r7)" >/dev/null; sp F "$(q 45.5 $((r5 + 600)) 20 $((r7 + 1)))" >/dev/null; [ "$(ino)" = "$i" ] && [ "$(jq -c "[.five_hour.resets_at, .seven_day.resets_at]" "$Q")" = "[$((r5 + 600)),$((r7 + 1))]" ]'
kill "${pid[@]}" 2>/dev/null; wait 2>/dev/null
t "M session sans quotas (clé d API) : n en reprend pas" 'i=$(ino); [ "$(lance <<<"{\"model\":{\"display_name\":\"M\"}}")" = M ] && [ "$(ino)" = "$i" ]'
t "M session de passerelle (spend_limit seul) : ni 5h ni 7j repris, fichier non réécrit" 'i=$(ino); [ "$(lance <<<"{\"model\":{\"display_name\":\"M\"},\"rate_limits\":{\"spend_limit\":{\"used_percentage\":30,\"resets_at\":$r7,\"used_usd\":3,\"limit_usd\":10}}}")" = M ] && [ "$(ino)" = "$i" ]'
# Processus jamais relevé (déploiement depuis une version précédente,
# quotas.json effacé) : daté de son démarrage, maintenant moins
# cost.total_duration_ms.
jq -n --argjson r5 $r5 --argjson r7 $r7 '{five_hour:{used_percentage:48,resets_at:$r5},seven_day:{used_percentage:68,resets_at:$r7}}' >"$Q"
t "M fichier d une version précédente (sans vu ni relevés), processus sans âge connu : la plus haute reste" '[ "$(pc <<<"$(q 10 $r5 5 $r7)")" = "48% 68% " ]'
t "M fichier d une version précédente, processus démarré depuis : sa lecture l emporte" '[ "$(pc <<<"$(q 10 $r5 5 $r7 60000)")" = "10% 5% " ] && [ "$(lu)" = "[10,$r5,5]" ]'
jq -n --argjson r7 $r7 --argjson ms $ms '{seven_day:{used_percentage:3,resets_at:$r7,vu:($ms - 3600000)}}' >"$Q"
t "M processus démarré avant la dernière lecture partagée, jamais relevé : sa lecture (d avant un reset) ne passe pas devant" '[ "$(pc <<<"$(q 10 $r5 68 $r7 7200000)")" = "10% 3% " ]'
t "M processus démarré après la dernière lecture partagée : sa première lecture l emporte" '[ "$(pc <<<"$(q 10 $r5 4 $r7 60000)")" = "10% 4% " ] && [ "$(lu)" = "[10,$r5,4]" ]'
jq -n --argjson r7 $r7 --argjson ms $ms '{seven_day:{used_percentage:68,resets_at:$r7,vu:($ms + 3600000)}}' >"$Q"
t "M lecture partagée datée dans le futur (horloge reculée depuis) : sans date, une lecture datée l emporte" '[ "$(pc <<<"$(q 10 $r5 3 $r7 60000)")" = "10% 3% " ] && [ "$(lu)" = "[10,$r5,3]" ]'
jq -n --argjson r5 $((r5 + 18000)) --argjson ms $ms '{five_hour:{used_percentage:5,resets_at:$r5,vu:($ms - 7200000)}}' >"$Q"
t "M fenêtre plus tardive de plus d une heure : l emporte sur la lecture d une fenêtre plus ancienne, même datée après" '[ "$(pc <<<"$(q 40 $r5 20 $r7 3600000)")" = "5% 20% " ]'
jq -n --argjson r5 $r5 --argjson ms $ms '{five_hour:{used_percentage:40,resets_at:$r5,vu:($ms - 60000)}}' >"$Q"
t "M fenêtre plus tardive côté session, datée avant le partage : l emporte aussi" '[ "$(pc <<<"$(q 5 $((r5 + 18000)) 20 $r7 7200000)")" = "5% 20% " ]'
# Heure de remise à zéro aberrante (en millisecondes, donc dans des milliers
# d'années). Avant : enregistrée, elle l'emportait sur toutes les lectures
# suivantes, dans toutes les sessions, jusqu'à la suppression de quotas.json.
rm -f "$Q"
t "M remise à zéro aberrante reçue : pourcentage affiché sans heure, rien enregistré, lecture suivante normale" '[ "$(lance <<<"{\"rate_limits\":{\"five_hour\":{\"used_percentage\":90,\"resets_at\":${r5}000}}}")" = "5h █████████░ 90%" ] && [ ! -e "$Q" ] && [ "$(pc <<<"$(q 12 $r5 20 $r7 60000)")" = "12% 20% " ] && [ "$(lu)" = "[12,$r5,20]" ]'
jq -n --argjson r5 "${r5}000" --argjson r7 $r7 '{five_hour:{used_percentage:90,resets_at:$r5,vu:0},seven_day:{used_percentage:30,resets_at:$r7},processus:[{pid:"1",five_hour:{used_percentage:90,resets_at:$r5,vu:0}}]}' >"$Q"
t "M remise à zéro aberrante déjà enregistrée : ignorée et retirée du fichier, relevés compris" '[ "$(pc <<<"$(q 12 $r5 20 $r7 60000)")" = "12% 20% " ] && [ "$(lu)" = "[12,$r5,20]" ] && [ "$(jq -c "[.processus[].pid] | index(\"1\")" "$Q")" = null ]'
# Shell pour parent (sh qui ne cède pas sa place au lanceur) : PPID neuf à
# chaque passage. Avant la garde : un relevé de plus et une réécriture à
# chaque passage.
sous_sh(){ sh -c '"$1"; :' sh "$L" | sed 's/\x1b\[[0-9;]*m//g'; }
jq -n --argjson r7 $r7 '{seven_day:{used_percentage:30,resets_at:$r7}}' >"$Q"
t "M lanceur sous un shell qui ne lui cède pas sa place : aucun relevé, règle d avant, plus réécrit" 'sous_sh <<<"$(q 10 $r5 20 $r7 60000)" >/dev/null; i=$(ino); [ "$(sous_sh <<<"$(q 10 $r5 20 $r7 60000)" | pcs)" = "10% 30% " ] && [ "$(ino)" = "$i" ] && [ "$(jq -c "[has(\"processus\"), .seven_day.vu]" "$Q")" = "[false,0]" ]'
jq -n --argjson r7 $r7 '{seven_day:{used_percentage:30,resets_at:$r7}}' >"$Q"
t "M barre-etat.jq sans pid (lanceur d une version précédente) : règle d avant, la plus haute, aucun relevé" '[ "$(./barre-etat.jq --rawfile partage "$Q" <<<"$(q 10 $r5 20 $r7 60000)" | tail -1 | jq -c "[.seven_day.used_percentage, .seven_day.vu, has(\"processus\")]")" = "[30,0,false]" ]'
jq -n --argjson r5 $r5 --argjson r7 $r7 --argjson m "$maintenant" '{seven_day:{used_percentage:20,resets_at:$r7},
	processus:(([range(40)] | map({pid:"p\(.)",seven_day:{used_percentage:20,resets_at:$r7,vu:.}}))
	          + [{pid:"close",five_hour:{used_percentage:9,resets_at:($m - 5)}},"abîmé",{pid:3,seven_day:{used_percentage:20,resets_at:$r7}}])}' >"$Q"
t "M relevés : 32 au plus, les derniers écrits gardés ; clos et abîmés retirés" 'pc <<<"$(q 20 $r5 20 $r7)" >/dev/null; [ "$(jq -c "[(.processus | length), .processus[0].pid, (.processus | map(.pid) | index(\"close\"))]" "$Q")" = "[32,\"p9\",null]" ]'
jq -n --argjson p $((maintenant - 5)) --argjson r $r7 '{five_hour:{used_percentage:64,resets_at:$p},seven_day:{used_percentage:30,resets_at:$r}}' > "$Q"
t "M lecture partagée close : ignorée et retirée du fichier" '[ "$(pc <<<"{\"rate_limits\":{\"seven_day\":{\"used_percentage\":20,\"resets_at\":$r7}}}")" = "30% " ] && [ "$(jq -c "has(\"five_hour\")" "$Q")" = false ]'
echo '{"five_hour":' > "$Q"
t "M fichier partagé abîmé : ignoré puis réécrit" '[ "$(pc <<<"$(q 40 $r5 20 $r7)")" = "40% 20% " ] && [ "$(lu)" = "[40,$r5,20]" ]'
t "M barre sur plusieurs lignes : rendue entière, rien enregistré" 'i=$(ino); [ "$(lance <<<"{\"workspace\":{\"project_dir\":\"/x/a\\nb\"}}")" = "a"$'"'"'\n'"'"'"b" ] && [ "$(ino)" = "$i" ]'
# Code du lanceur lui-même (celui de pc serait celui de tr). Root (conteneur)
# écrit quand même dans un dossier en lecture seule : ce pouvoir lui est
# retiré le temps du cas.
sans_root=(); [ "$(id -u)" != 0 ] || sans_root=(setpriv "--bounding-set=-dac_override,-dac_read_search" "--inh-caps=-dac_override,-dac_read_search")
chmod 555 "$SB/data/barre-etat-claude"; brut=$("${sans_root[@]}" "$L" <<<"$(q 99 $r5 20 $r7)"); c=$?; chmod 755 "$SB/data/barre-etat-claude"
t "M dossier en lecture seule : barre intacte, code 0, pas de reste" '[ "$(pcs <<<"$brut")" = "99% 20% " ] && [ $c = 0 ] && [ "$(lu)" = "[40,$r5,20]" ] && [ -z "$(ls -A "$SB/data/barre-etat-claude" | grep -v -x -e barre-etat.jq -e barre-etat.sh -e releves.sh -e releves.essai -e quotas.json -e statusline-precedente.json)" ]'
# quotas.json qui n'est pas un fichier ordinaire : jq échouait sur un
# dossier (barre vide) et resterait bloqué sur un tube nommé ; mv rangeait
# la copie dans le dossier.
mv "$Q" "$Q.garde"; mkdir "$Q"; brut=$("$L" <<<"$(q 40 $r5 20 $r7)"); c=$?; dedans=$(ls -A "$Q"); rm -rf "$Q"
t "M quotas.json devenu un dossier : ignoré, barre intacte, code 0, rien rangé dedans" '[ "$(pcs <<<"$brut")" = "40% 20% " ] && [ $c = 0 ] && [ -z "$dedans" ]'
mkfifo "$Q"; brut=$(timeout 5 "$L" <<<"$(q 40 $r5 20 $r7)"); c=$?; [ -p "$Q" ]; p=$?; rm -f "$Q"; mv "$Q.garde" "$Q"
t "M quotas.json devenu un tube nommé : ignoré sans blocage, laissé tel quel, barre intacte, code 0" '[ "$(pcs <<<"$brut")" = "40% 20% " ] && [ $c = 0 ] && [ $p = 0 ] && [ "$(lu)" = "[40,$r5,20]" ]'
t "M JSON invalide : code non nul" '! "$L" <<<"pas du json" >/dev/null 2>&1'
# R : coût jamais affiché ; bilan de RTK des versions d'avant le 2026-11-10
# (bilan-rtk.txt) retiré. rtk n'est lancé que par releves.sh.
attendre_releves
C="$SB/data/barre-etat-claude/bilan-rtk.txt"
e='{"model":{"display_name":"M"},"effort":{"level":"high"},"cost":{"total_cost_usd":3}}'
t "R lanceur : coût jamais affiché, aucun bilan-rtk.txt écrit, rtk sans rien à dire → pas de segment" '[ "$(lance <<<"$e")" = "M | high" ] && attendre_releves && [ ! -e "$C" ] && [ ! -e "$SB/data/barre-etat-claude/rtk.json" ]'
printf '%s\n%s' "$maintenant" "$bilan51" >"$C"; touch "$C.456"; a=$(appels); run ./install.sh >"$SB/out" 2>&1
t "R réinstallation sur une version avec bilan-rtk.txt : bilan et restes d écriture retirés, installeur sans relevé" '[ ! -e "$C" ] && [ ! -e "$C.456" ] && [ "$(appels)" = "$a" ]'
attendre_releves; touch "$Q.123" "$C" "$C.456"; run ./uninstall.sh >/dev/null 2>&1
t "M désinstallé : quotas, bilan de RTK et restes d écriture supprimés avec le dossier" '[ ! -e "$SB/data/barre-etat-claude" ]'
# X : relevés lents (releves.sh, lancé en arrière-plan par le lanceur) et
# segments extra (usage supplémentaire) et rtk qu'ils alimentent.
nbsp=$'\xc2\xa0'
eu='{"is_enabled":true,"monthly_limit":10000,"used_credits":5725.0,"utilization":57.25,"currency":"EUR","decimal_places":2,"disabled_reason":null}'
ext(){ printf '{"vu":%s,"extra_usage":%s}' "${2:-$(date +%s)}" "$1"; }
rg(){ printf '{"vu":%s,"summary":{"total_saved":%s,"avg_savings_pct":31.2}}' "${2:-$(date +%s)}" "$1"; }
maintenant=$(date +%s)
t "X barre : extra → part de la limite mensuelle, en jaune à 57 %, et ce qu il reste en euros" '[ "$(barre --arg extras "$(ext "$eu")" <<<"{}")" = "extra ██████░░░░ 57% reste 42,75${nbsp}€" ] && [[ "$(./barre-etat.jq --arg extras "$(ext "$eu")" <<<"{}")" == *$'"'"'\e[33m57%'"'"'* ]]'
t "X barre : extra sans utilization → calculée ; limite dépassée → 100 %, reste 0 ; dollars, sans décimales" '[ "$(barre --arg extras "$(ext "{\"is_enabled\":true,\"monthly_limit\":5000,\"used_credits\":1250,\"currency\":\"USD\",\"decimal_places\":2}")" <<<"{}")" = "extra ███░░░░░░░ 25% reste 37,50${nbsp}\$" ] && [ "$(barre --arg extras "$(ext "{\"is_enabled\":true,\"monthly_limit\":200,\"used_credits\":250,\"currency\":\"USD\",\"decimal_places\":0}")" <<<"{}")" = "extra ██████████ 100% reste 0${nbsp}\$" ]'
t "X barre : extra désactivé, null, relevé de plus de 6 h, abîmé → pas de segment" '(for x in "$(ext "${eu/true/false}")" "$(ext null)" "$(ext "$eu" $((maintenant - 21700)))" "pas du json" "[1]"; do [ -z "$(barre --arg extras "$x" <<<"{}")" ] || exit 1; done)'
t "X barre : rtk → tokens économisés en vert et leur part" '[ "$(barre --arg rtk "$(rg 84000)" <<<"{}")" = "rtk −84k (31%)" ] && [[ "$(./barre-etat.jq --arg rtk "$(rg 84000)" <<<"{}")" == *$'"'"'\e[32m−84k\e[0m'"'"'* ]]'
t "X barre : rtk à 0, relevé de plus d une heure, sans heure, abîmé → pas de segment" '(for x in "$(rg 0)" "$(rg 84000 $((maintenant - 3700)))" "{\"summary\":{\"total_saved\":5}}" "pas du json"; do [ -z "$(barre --arg rtk "$x" <<<"{}")" ] || exit 1; done)'
t "X barre : ordre … 7j | extra | rtk" '[[ "$(barre --arg extras "$(ext "$eu")" --arg rtk "$(rg 84000)" <<<"$complet")" =~ \|\ 7j\ [^|]+\ \|\ extra\ [^|]+\ \|\ rtk\ −84k\ \(31%\)$ ]]'
a=$(appels); run ./install.sh >/dev/null 2>&1
D="$SB/data/barre-etat-claude"; R="$D/releves.sh"; E="$D/releves.essai"; L="$D/barre-etat.sh"
t "X installé : chemins absolus de jq et de rtk inscrits dans releves.sh, aucun relevé lancé par l installeur" '[ "$(grep -c -x -e "jq='"'"'$(type -P jq)'"'"'" -e "rtk='"'"'$SB/bin/rtk'"'"'" "$R")" = 2 ] && attendre_releves && [ ! -e "$E" ] && [ "$(appels)" = "$a" ]'
jeton=sk-ant-oat01-ESSAI_jeton-123
identifiants(){ printf '{"claudeAiOauth":{"accessToken":"%s"}}' "$1" >"$SB/conf/.credentials.json"; }
identifiants "$jeton"
echo '{"summary":{"total_commands":10,"total_input":1000,"total_output":700,"total_saved":300,"avg_savings_pct":27.5,"total_time_ms":5}}' >"$SB/rtk.sortie"
echo '{"five_hour":{"utilization":10},"extra_usage":'"$eu"'}' >"$SB/curl.reponse"
rm -f "$SB/rtk.appels" "$SB/curl.appels"
"$R"; c=$?
t "X premier relevé : rtk.json (totaux seuls) et extras.json (extra_usage seul), datés ; heures des essais inscrites ; verrou retiré" '[ $c = 0 ] && [ "$(jq -c "[.summary, (.vu | type)]" "$D/rtk.json")" = "[{\"total_saved\":300,\"avg_savings_pct\":27.5},\"number\"]" ] && [ "$(jq -c "[keys, .extra_usage.utilization]" "$D/extras.json")" = "[[\"extra_usage\",\"vu\"],57.25]" ] && read -r a b <"$E" && [ "$a" = "$b" ] && [ "$a" -ge "$maintenant" ] && [ ! -e "$D/releves.verrou" ]'
t "X jeton : passé à curl par l entrée standard, jamais en argument ; seule requête : l endpoint d usage" '! grep -qF "$jeton" "$SB/curl.args" && grep -qxF "header = \"Authorization: Bearer $jeton\"" "$SB/curl.stdin" && grep -qx https://api.anthropic.com/api/oauth/usage "$SB/curl.args" && [ "$(appels curl)" = 1 ] && [ "$(appels)" = 1 ]'
"$R"
t "X relevés récents : relancé aussitôt, ni rtk ni requête" '[ "$(appels)" = 1 ] && [ "$(appels curl)" = 1 ]'
n=$(date +%s); echo "$((n - 31)) $((n - 10))" >"$E"; "$R"
t "X rtk dû (31 s), extra pas encore (10 s) : rtk seul relancé" '[ "$(appels)" = 2 ] && [ "$(appels curl)" = 1 ]'
echo "$((n + 999)) $((n + 999))" >"$E"; "$R"
t "X heures dans le futur (horloge reculée) : les deux relevés refaits" '[ "$(appels)" = 3 ] && [ "$(appels curl)" = 2 ]'
cp "$D/extras.json" "$SB/x.json"; echo 22 >"$SB/curl.code"; echo "0 0" >"$E"; "$R"; c=$?; rm -f "$SB/curl.code"; "$R"
t "X requête refusée : extras.json gardé, code 0, essai compté (pas de nouvelle requête aussitôt)" '[ $c = 0 ] && cmp -s "$SB/x.json" "$D/extras.json" && [ "$(appels curl)" = 3 ]'
echo '{"five_hour":{"utilization":10}}' >"$SB/curl.reponse"; echo "0 0" >"$E"; "$R"; cmp -s "$SB/x.json" "$D/extras.json"; c1=$?
echo '{"extra_usage":null}' >"$SB/curl.reponse"; echo "0 0" >"$E"; "$R"
t "X réponse sans extra_usage : extras.json gardé ; extra_usage à null : gardé tel quel, segment retiré" '[ $c1 = 0 ] && [ "$(jq -c .extra_usage "$D/extras.json")" = null ] && [ -z "$(barre --rawfile extras "$D/extras.json" <<<"{}")" ]'
rm -f "$SB/conf/.credentials.json"; echo "0 0" >"$E"; "$R"; c1=$(appels curl)
identifiants 'abc\" -o \"/tmp/x'; echo "0 0" >"$E"; "$R"
t "X jeton absent, ou avec un guillemet (option de curl glissée) : aucune requête, rtk relevé quand même" '[ $c1 = 5 ] && [ "$(appels curl)" = 5 ] && [ "$(appels)" = 8 ]'
identifiants "$jeton"; echo '{"five_hour":{},"extra_usage":'"$eu"'}' >"$SB/curl.reponse"
cp "$D/rtk.json" "$SB/r.json"; echo 1 >"$SB/rtk.code"; echo "0 0" >"$E"; "$R"; c=$?; rm -f "$SB/rtk.code"; cmp -s "$SB/r.json" "$D/rtk.json"; c1=$?
mkdir -p "$SB/min"; for x in mkdir find rmdir date mv rm timeout cat; do ln -sf "$(type -P "$x")" "$SB/min/$x"; done; ln -sf "$SB/bin/curl" "$SB/min/curl"
mv "$SB/bin/rtk" "$SB/rtk.de-cote"; echo "0 0" >"$E"; env PATH="$SB/min" "$R"; c2=$?; mv "$SB/rtk.de-cote" "$SB/bin/rtk"
t "X rtk en échec : rtk.json gardé ; rtk introuvable (chemin inscrit disparu, absent du PATH) : rtk.json retiré" '[ $c = 0 ] && [ $c1 = 0 ] && [ $c2 = 0 ] && [ ! -e "$D/rtk.json" ] && [ -s "$D/extras.json" ]'
a=$(appels); mkdir "$D/releves.verrou"; touch -d "50 seconds ago" "$D/releves.verrou"; echo "0 0" >"$E"; "$R"; c1=$(appels); [ -d "$D/releves.verrou" ]; c2=$?
touch -d "70 seconds ago" "$D/releves.verrou"; "$R"
t "X verrou de moins d une minute (autre relevé en cours) : rien relevé ; de plus d une minute : repris puis retiré" '[ "$c1" = "$a" ] && [ $c2 = 0 ] && [ "$(appels)" = $((a + 1)) ] && [ ! -e "$D/releves.verrou" ]'
rm -f "$E"; mkdir "$E"; a=$(appels); b=$(appels curl); "$R"; lance <<<"{}" >/dev/null; attendre_releves
t "X releves.essai qui n est pas un fichier : rien relevé, rien rangé dedans, lanceur sans relevé" '[ "$(appels)" = "$a" ] && [ "$(appels curl)" = "$b" ] && [ -z "$(ls -A "$E")" ]'
rmdir "$E"; rg 84000 >"$D/rtk.json"; ext "$eu" >"$D/extras.json"; n=$(date +%s); echo "$n $n" >"$E"; a=$(appels)
t "X lanceur, relevés récents : extra et rtk lus dans extras.json et rtk.json, releves.sh pas lancé" '[ "$(lance <<<"{\"model\":{\"display_name\":\"M\"}}")" = "M | extra ██████░░░░ 57% reste 42,75${nbsp}€ | rtk −84k (31%)" ] && attendre_releves && [ "$(appels)" = "$a" ]'
echo 3 >"$SB/rtk.pause"; echo "0 0" >"$E"; t0=$(date +%s%N); o=$(lance <<<"{\"model\":{\"display_name\":\"M\"}}"); t1=$(date +%s%N); attendre_releves; rm -f "$SB/rtk.pause"
t "X lanceur, relevé dû : la barre n attend pas rtk (3 s), relevé fait en arrière-plan" '[ $(((t1 - t0) / 1000000)) -lt 1500 ] && [ "${o%% |*}" = M ] && [ "$(appels)" = $((a + 1)) ] && [ "$(jq .summary.total_saved "$D/rtk.json")" = 300 ]'
n=$(date +%s); echo "$n $n" >"$E"; rm -f "$D/rtk.json" "$D/extras.json"; mkdir "$D/rtk.json"; mkfifo "$D/extras.json"
o=$(timeout 5 "$L" <<<"{\"model\":{\"display_name\":\"M\"}}"); c=$?; rmdir "$D/rtk.json"; rm -f "$D/extras.json"
t "X lanceur : rtk.json en dossier, extras.json en tube nommé → ignorés sans blocage, barre intacte, code 0" '[ $c = 0 ] && [ "$o" = M ]'
# « 08 » : lu en octal, erreur de calcul qui arrêtait le shell (barre vide
# à chaque passage, relevé jamais refait).
a=$(appels); echo "08 09" >"$E"; o=$("$L" <<<"{\"model\":{\"display_name\":\"M\"}}" 2>/dev/null); c=$?; attendre_releves
t "X releves.essai avec un zéro en tête : barre intacte, code 0, relevé refait, heures réécrites" '[ $c = 0 ] && [ "${o%% |*}" = M ] && [ "$(appels)" = $((a + 1)) ] && grep -qxE "[1-9][0-9]+ [1-9][0-9]+" "$E"'
# Décision du lanceur seule : releves.sh remplacé par un témoin qui compte
# ses lancements (remis par la réinstallation qui suit).
printf '#!/bin/sh\necho x >>%s\n' "'$SB/releves.appels'" >"$R"
n=$(date +%s); echo "$((n - 29)) $((n - 179))" >"$E"; lance <<<"{}" >/dev/null; sleep 0.3; c1=$(appels releves)
echo "$((n - 31)) $n" >"$E"; lance <<<"{}" >/dev/null; sleep 0.3; c2=$(appels releves)
echo "$n $((n - 181))" >"$E"; lance <<<"{}" >/dev/null; sleep 0.3; c3=$(appels releves)
echo "$n $((n + 999))" >"$E"; lance <<<"{}" >/dev/null; sleep 0.3; c4=$(appels releves)
echo "abc" >"$E"; lance <<<"{}" >/dev/null; sleep 0.3; c5=$(appels releves)
rm -f "$E"; mkdir "$E"; lance <<<"{}" >/dev/null; sleep 0.3; c6=$(appels releves); rmdir "$E"
t "X lanceur : releves.sh lancé seulement si dû (rtk 30 s, extra 3 min, heure future ou illisible), jamais si releves.essai est un dossier" '[ "$c1 $c2 $c3 $c4 $c5 $c6" = "0 1 2 3 4 4" ]'
ext "$eu" >"$D/extras.json"; cp "$D/extras.json" "$SB/x.json"; touch "$D/extras.sh" "$D/extras.essai"; mkdir "$D/extras.verrou"; run ./install.sh >/dev/null 2>&1; c=$?
t "X réinstallation sur la version du 2026-12-10 : extras.sh, extras.essai et extras.verrou retirés, extras.json gardé" '[ $c = 0 ] && [ ! -e "$D/extras.sh" ] && [ ! -e "$D/extras.essai" ] && [ ! -e "$D/extras.verrou" ] && cmp -s "$SB/x.json" "$D/extras.json" && [ -x "$R" ]'
attendre_releves; mkdir "$D/releves.verrou"; (sleep 1; echo "{}" >"$D/extras.json"; rmdir "$D/releves.verrou") &
t0=$(date +%s%N); run ./uninstall.sh >/dev/null 2>&1; t1=$(date +%s%N); wait $!
t "X désinstallation pendant un relevé : attend sa fin (1 s), puis supprime tout, ce qu il a écrit compris" '[ ! -e "$D" ] && [ $(((t1 - t0) / 1000000)) -ge 900 ]'
run ./install.sh >/dev/null 2>&1; attendre_releves; mkdir -p "$D/releves.verrou" "$D/extras.verrou"; touch -d "70 seconds ago" "$D/releves.verrou"
touch "$D/rtk.json" "$D/rtk.json.12" "$D/extras.json.34" "$E" "$E.56" "$D/extras.sh"; t0=$(date +%s); run ./uninstall.sh >/dev/null 2>&1; t1=$(date +%s)
t "X désinstallé : relevés, heures, verrous (abandonnés : sans attente) et restes d écriture supprimés avec le dossier" '[ ! -e "$D" ] && [ $((t1 - t0)) -le 2 ]'
rm -f "$SB/conf/.credentials.json" "$SB/rtk.sortie" "$SB/curl.reponse"
# N : un dossier à la place d'un fichier de la barre. Avant : mv rangeait la
# copie dedans, ou rm et l'écriture de la précédente arrêtaient l'installeur
# (réglages non posés) et le désinstalleur (sans message de fin).
D="$SB/data/barre-etat-claude"; cp "$S" "$SB/n.json"; b=$(nbak)
t "N barre-etat.jq, barre-etat.sh, releves.sh, releves.essai ou précédente en dossier : refus avant toute écriture, rien rangé dedans, réglages intacts" '(for f in barre-etat.jq barre-etat.sh releves.sh releves.essai statusline-precedente.json; do rm -rf "$D"; mkdir -p "$D/$f"; run ./install.sh >/dev/null 2>&1; [ $? = 1 ] && [ "$(ls -A "$D")" = "$f" ] && [ -z "$(ls -A "$D/$f")" ] && cmp -s "$SB/n.json" "$S" && [ $(nbak) = $b ] || exit 1; done)'
rm -rf "$D"; mkdir -p "$D/bilan-rtk.txt/x"; run ./install.sh >/dev/null 2>&1; c=$?
t "N bilan-rtk.txt en dossier : installation complète, code 0, dossier laissé" '[ $c = 0 ] && [ -d "$D/bilan-rtk.txt/x" ] && jq -e ".statusLine.command|test(\"barre-etat.sh$\")" "$S" >/dev/null && [ -x "$D/barre-etat.sh" ]'
mkdir -p "$D/quotas.json/x"; touch "$D/quotas.json.7"; run ./uninstall.sh >"$SB/out" 2>&1; c=$?
t "N quotas.json en dossier : désinstallation complète, code 0, seuls les dossiers restent, message de fin" '[ $c = 0 ] && cmp -s "$SB/n.json" "$S" && [ "$(ls -A "$D" | tr "\n" " ")" = "bilan-rtk.txt quotas.json " ] && grep -q "laissé en place" "$SB/out"'
rm -rf "$D"
# P : un des trois fichiers ne passe pas son essai. Avant : barre-etat.jq et
# releves.sh déjà remplacés, l'ancien lanceur gardé, releves.essai perdu.
mkdir -p "$SB/p"; cp barre-etat.jq barre-etat.sh releves.sh install.sh "$SB/p/"
echo '# version suivante' | tee -a "$SB/p/barre-etat.jq" >>"$SB/p/releves.sh"; printf '#!/bin/sh\nexit 3\n' >"$SB/p/barre-etat.sh"
rm -f "$S"; cp "$SB/orig.json" "$S"; b=$(nbak); run "$SB/p/install.sh" >/dev/null 2>&1; c=$?
t "P lanceur en échec, première installation : code 1, rien laissé, réglages intacts" '[ $c = 1 ] && [ ! -e "$D" ] && cmp -s "$SB/orig.json" "$S" && [ "$(nbak)" = "$b" ]'
run ./install.sh >/dev/null 2>&1; echo "123 456" >"$D/releves.essai"; rm -rf "$SB/avant"; cp -a "$D" "$SB/avant"
run "$SB/p/install.sh" >/dev/null 2>&1; c1=$?
cp barre-etat.sh "$SB/p/"; echo 'fi' >>"$SB/p/releves.sh"; run "$SB/p/install.sh" >/dev/null 2>&1; c2=$?
t "P lanceur ou releves.sh en échec sur une version installée : code 1, elle reste entière, releves.essai compris" '[ $c1$c2 = 11 ] && diff -r "$SB/avant" "$D" >/dev/null'
run ./uninstall.sh >/dev/null 2>&1
# O : CDPATH exporté (cd allait d'abord dans le dossier du même nom trouvé
# par CDPATH, ici un leurre, et doublait le chemin : installation refusée) ;
# jq trouvé par une entrée relative du PATH (ligne #! relative : installation
# réussie, mais barre cassée hors du dossier d'où l'installeur était lancé).
projet=$PWD; cp "$SB/orig.json" "$S"; mkdir -p "$SB/vrai/projet" "$SB/leurre/projet" "$SB/w2/outils"
cp barre-etat.jq barre-etat.sh releves.sh install.sh uninstall.sh "$SB/vrai/projet/"; cp barre-etat.sh "$SB/leurre/projet/"
printf '#!/usr/bin/env -S jq -rf\n"leurre"\n' >"$SB/leurre/projet/barre-etat.jq"; chmod 755 "$SB/leurre/projet/barre-etat.jq"
ok_depuis_racine(){ [ "$(cd / && sh -c "$(jq -r .statusLine.command "$S")" <<<"{\"model\":{\"display_name\":\"ok\"}}")" = ok ]; }
(cd "$SB/vrai" && run env CDPATH="$SB/leurre" projet/install.sh >/dev/null 2>&1); c=$?
t "O CDPATH exporté vers un leurre du même nom : barre prise à côté de l installeur, lancée depuis /" '[ $c = 0 ] && ! grep -q leurre "$D/barre-etat.jq" && ok_depuis_racine'
run ./uninstall.sh >/dev/null 2>&1; ln -s "$(type -P jq)" "$SB/w2/outils/jq"
(cd "$SB/w2" && run env PATH="outils:$PATH" "$projet/install.sh" >/dev/null 2>&1); c=$?
t "O jq trouvé par une entrée relative du PATH : ligne #! absolue, lien gardé, barre lancée depuis /" '[ $c = 0 ] && [ "$(head -1 "$D/barre-etat.jq")" = "#!$SB/w2/outils/jq -rf" ] && ok_depuis_racine'
run ./uninstall.sh >/dev/null 2>&1
# command -v rendait le nom d'une fonction jq exportée, pas un chemin.
(jq(){ command jq "$@"; }; export -f jq; run ./install.sh >/dev/null 2>&1); c=$?
t "O fonction jq exportée : ignorée, ligne #! vers l exécutable du PATH" '[ $c = 0 ] && [ "$(head -1 "$D/barre-etat.jq")" = "#!$(type -P jq) -rf" ] && ok_depuis_racine'
run ./uninstall.sh >/dev/null 2>&1
t "O désinstallé : réglages d origine, dossier supprimé" 'cmp -s "$SB/orig.json" "$S" && [ ! -e "$D" ]'
echo "$ok OK, $ko KO"; [ $ko = 0 ]
