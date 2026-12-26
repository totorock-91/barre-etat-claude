#!/bin/bash
# Installe la barre d'état dans Claude Code.
#   - copie barre-etat.jq (ligne #! réécrite vers le chemin absolu de jq),
#     releves.sh (chemins absolus de jq et de rtk inscrits) et le lanceur
#     barre-etat.sh dans ${XDG_DATA_HOME:-~/.local/share}/barre-etat-claude/
#     (restes de versions précédentes retirés : bilan-rtk.txt, extras.sh) ;
#   - pose le bloc statusLine de ${CLAUDE_CONFIG_DIR:-~/.claude}/settings.json,
#     sans toucher au reste du fichier ;
#   - garde la statusLine précédente pour que uninstall.sh la rétablisse.
# Relançable : une réinstallation met à jour la copie et le réglage.

# shellcheck disable=SC2016 # programmes jq entre apostrophes
set -euo pipefail
# CDPATH exporté : cd irait d'abord dans un dossier du même nom trouvé par
# CDPATH (une autre copie du projet) et ajouterait son chemin à celui de pwd.
unset CDPATH

usage() {
	cat <<'FIN'
Usage : ./install.sh [--rafraichissement N]

  --rafraichissement N   relance la barre toutes les N secondes (défaut : 1).
                         0 = seulement quand Claude Code change quelque chose
                         (réponse, modèle, effort, largeur du terminal…) :
                         moins de processus, mais quotas figés pendant le
                         travail des sous-agents.
FIN
}

rafraichissement=1
while [ $# -gt 0 ]; do
	case $1 in
		--rafraichissement) [ $# -ge 2 ] || { usage >&2; exit 2; }; rafraichissement=$2; shift 2 ;;
		--rafraichissement=*) rafraichissement=${1#*=}; shift ;;
		-h|--aide|--help) usage; exit 0 ;;
		*) echo "Option inconnue : $1" >&2; usage >&2; exit 2 ;;
	esac
done
case $rafraichissement in
	''|*[!0-9]*) echo "--rafraichissement attend un entier >= 0, reçu : $rafraichissement" >&2; exit 2 ;;
esac

source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source_jq=$source_dir/barre-etat.jq
source_sh=$source_dir/barre-etat.sh
source_releves=$source_dir/releves.sh
config_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
reglages=$config_dir/settings.json
# Norme XDG : un XDG_DATA_HOME relatif est invalide et ignoré. Gardé, il
# donnerait une commande relative, introuvable hors du dossier courant.
case ${XDG_DATA_HOME-} in /*) data_home=$XDG_DATA_HOME ;; *) data_home=$HOME/.local/share ;; esac
dest=$data_home/barre-etat-claude
script=$dest/barre-etat.jq
lanceur=$dest/barre-etat.sh
releves=$dest/releves.sh
precedente=$dest/statusline-precedente.json
# Commandes reconnues comme celles de cette barre (installée, ou l'ancien
# barre-etat.sh lancé depuis le dossier du projet) : jamais gardées comme
# « statusLine précédente ».
motif='barre-etat-claude/barre-etat\.(jq|sh)'"'"'?$'

erreur() { echo "Erreur : $*" >&2; exit 1; }
# Copie de settings.json sous un nom libre : deux passages dans la même
# seconde ne doivent pas écraser la première sauvegarde.
sauvegarder() {
	local base n=1
	base=$reglages.bak-barre-etat-$(date +%Y%m%d-%H%M%S)
	sauvegarde=$base
	while [ -e "$sauvegarde" ]; do sauvegarde=$base-$n; n=$((n + 1)); done
	cp -p -- "$reglages" "$sauvegarde"
}

# --- Vérifications, avant toute écriture --------------------------------
[ -f "$source_jq" ] || erreur "barre-etat.jq introuvable à côté de install.sh ($source_dir)."
[ -f "$source_sh" ] || erreur "barre-etat.sh introuvable à côté de install.sh ($source_dir)."
[ -f "$source_releves" ] || erreur "releves.sh introuvable à côté de install.sh ($source_dir)."
jq=$(type -P jq) || erreur "jq est requis (paquet « jq » de la distribution)."
# Chemin absolu, lien gardé : une entrée relative du PATH (« outils ») ferait
# une ligne #! valable seulement depuis le dossier courant ; un lien résolu
# (linuxbrew, nix) figerait le dossier d'une version de jq, retiré à sa mise
# à jour suivante.
absolu() { case $1 in /*) echo "$1" ;; *) echo "$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")" ;; esac; }
jq=$(absolu "$jq")
# rtk (facultatif, segment rtk) : même règle. Absent ici, releves.sh le
# cherchera dans le PATH de Claude Code à chaque relevé.
rtk=$(type -P rtk) && rtk=$(absolu "$rtk") || rtk=
# Un dossier à la place d'un fichier de la barre : mv y rangerait la copie,
# l'écriture de la précédente échouerait en cours de route.
for f in "$script" "$releves" "$lanceur" "$precedente" "$dest/releves.essai"; do
	[ ! -d "$f" ] || erreur "$f est un dossier, à retirer à la main : rien n'a été modifié."
done
"$jq" -rf "$source_jq" <<<'{}' >/dev/null 2>&1 \
	|| erreur "$jq ne sait pas exécuter barre-etat.jq : jq >= 1.6 requis ($("$jq" --version 2>&1))."

# Suit un lien symbolique (dotfiles), même cassé : la cible est créée et le
# lien gardé, au lieu d'être remplacé par un fichier ordinaire.
if [ -L "$reglages" ]; then
	reglages=$(readlink -f -- "$reglages") \
		|| erreur "$config_dir/settings.json est un lien impossible à suivre (dossier cible absent, ou boucle) : rien n'a été modifié."
fi
if [ -e "$reglages" ]; then
	# Lu en entier (-s) : un fichier à plusieurs valeurs passerait (une
	# réponse par valeur), puis serait réécrit sans les suivantes.
	"$jq" -se 'length == 1 and (.[0] | type == "object")' "$reglages" >/dev/null 2>&1 \
		|| erreur "$reglages n'est pas un objet JSON valide : rien n'a été modifié."
fi

# La commande passe par un shell : chemin cité seulement s'il le faut.
commande=$("$jq" -rn --arg p "$lanceur" '$p | if test("^[A-Za-z0-9_./+-]+$") then . else @sh end')

# --- Copie du script et du lanceur ----------------------------------------
# Les trois fichiers sont préparés et essayés dans un dossier à part, puis
# posés ensemble : un essai raté laisse la version installée entière, au lieu
# d'un mélange des deux. Ce dossier est dans $dest : même système de
# fichiers, donc des mv atomiques.
mkdir -p -- "$dest"
tmp=$(mktemp -d "$dest/.installation.XXXXXX")
# rmdir : première installation ratée, dossier vide retiré aussi.
trap 'rm -rf -- "$tmp"; rmdir -- "$dest" 2>/dev/null || true' EXIT
{ printf '#!%s -rf\n' "$jq"; tail -n +2 -- "$source_jq"; } >"$tmp/barre-etat.jq"
# releves.sh : lignes « jq=jq » et « rtk=rtk » remplacées par les chemins
# absolus, cités pour sh. Pas d'essai : il interrogerait le réseau.
cite() { "$jq" -rn --arg p "$1" '$p | @sh'; }
jq_cite=$(cite "$jq"); rtk_cite=$(cite "$rtk"); remplaces=0
while IFS= read -r ligne || [ -n "$ligne" ]; do
	case $ligne in
		jq=jq) ligne="jq=$jq_cite"; remplaces=$((remplaces + 1)) ;;
		rtk=rtk) ligne="rtk=$rtk_cite"; remplaces=$((remplaces + 1)) ;;
	esac
	printf '%s\n' "$ligne"
done <"$source_releves" >"$tmp/releves.sh"
[ $remplaces = 2 ] || erreur "releves.sh sans ses lignes jq=jq et rtk=rtk : rien n'a été modifié."
cp -- "$source_sh" "$tmp/barre-etat.sh"
chmod 755 -- "$tmp/barre-etat.jq" "$tmp/releves.sh" "$tmp/barre-etat.sh"
# Essais lancés depuis / : un interpréteur ou un chemin qui dépend du dossier
# courant échoue ici, et non plus tard dans Claude Code (barre vide).
(cd / && "$tmp/barre-etat.jq" <<<'{}') >/dev/null \
	|| erreur "la copie du script ne s'exécute pas (voir le message de jq ci-dessus) : rien n'a été modifié."
sh -n "$tmp/releves.sh" || erreur "la copie de releves.sh n'est pas un script sh valide : rien n'a été modifié."
# Lanceur essayé sur {} : sans quotas, il n'écrit pas quotas.json. Ce
# releves.essai, propre au dossier d'essai, dit « tout vient d'être relevé » :
# l'installeur ne lance ni rtk ni de requête. Celui de la barre installée
# n'est pas touché (absent : le premier passage dans Claude Code relève tout
# de suite).
maintenant=$(date +%s)
printf '%s %s\n' "$maintenant" "$maintenant" >"$tmp/releves.essai"
(cd / && "$tmp/barre-etat.sh" <<<'{}') >/dev/null \
	|| erreur "le lanceur ne s'exécute pas (voir le message ci-dessus) : rien n'a été modifié."
# Remplacements atomiques : Claude Code ne lit jamais un fichier à moitié
# écrit. Lanceur posé après les scripts qu'il appelle.
mv -f -- "$tmp/barre-etat.jq" "$script"
mv -f -- "$tmp/releves.sh" "$releves"
mv -f -- "$tmp/barre-etat.sh" "$lanceur"
rm -rf -- "$tmp"
trap - EXIT
# Restes des versions précédentes, plus lus : bilan de RTK gardé par le
# lanceur jusqu'au 2026-11-10 ; extras.sh et son heure d'essai (relevé de
# l'usage supplémentaire du 2026-12-10, remplacé par releves.sh, qui garde
# extras.json). Un dossier de ce nom n'est pas à la barre : laissé (rm
# échouerait et arrêterait l'installation avant les réglages), sauf le
# verrou vide d'extras.sh.
for f in "$dest/bilan-rtk.txt" "$dest"/bilan-rtk.txt.* "$dest/extras.sh" "$dest/extras.essai"; do
	if [ ! -d "$f" ] || [ -L "$f" ]; then rm -f -- "$f"; fi
done
rmdir -- "$dest/extras.verrou" 2>/dev/null || true

# --- Réglages de Claude Code ----------------------------------------------
mkdir -p -- "$config_dir"
sauvegarde=""
if [ -e "$reglages" ]; then
	# statusLine précédente gardée seulement si ce n'est pas déjà celle-ci.
	if ! "$jq" -e --arg m "$motif" '.statusLine.command? // "" | test($m)' "$reglages" >/dev/null; then
		"$jq" '.statusLine // null' "$reglages" >"$precedente"
	fi
	tmp=$(mktemp "$reglages.XXXXXX")
	trap 'rm -f -- "$tmp"' EXIT
	cp -p -- "$reglages" "$tmp"   # garde les droits (600) du fichier d'origine
	entree=$reglages
else
	tmp=$(mktemp "$reglages.XXXXXX")
	trap 'rm -f -- "$tmp"' EXIT
	chmod 600 -- "$tmp"
	echo null >"$precedente"
	entree=/dev/null
fi
# Les autres clés de la statusLine (padding, hideVimModeIndicator…) sont
# des réglages d'affichage de l'utilisateur : gardées.
"$jq" -n --arg c "$commande" --argjson r "$rafraichissement" '
	(input? // {}) | .statusLine = ({type: "command", command: $c}
		+ (if $r > 0 then {refreshInterval: $r} else {} end)
		+ (.statusLine | objects // {} | del(.type, .command, .refreshInterval)))' "$entree" >"$tmp"
if [ "$entree" != /dev/null ] && cmp -s -- "$tmp" "$reglages"; then
	rm -f -- "$tmp"   # déjà à jour : ni réécriture ni sauvegarde
else
	if [ "$entree" != /dev/null ]; then
		sauvegarder
	fi
	mv -f -- "$tmp" "$reglages"
fi
trap - EXIT

# --- Vérification ---------------------------------------------------------
if [ -n "$sauvegarde" ] && ! cmp -s <("$jq" 'del(.statusLine)' "$sauvegarde") <("$jq" 'del(.statusLine)' "$reglages"); then
	erreur "le reste de $reglages a changé ; sauvegarde intacte : $sauvegarde"
fi
exemple='{"workspace":{"project_dir":"/exemple/projet"},"model":{"display_name":"Opus"},"effort":{"level":"high"},
	"context_window":{"used_percentage":23,"context_window_size":200000,"total_input_tokens":46000},
	"rate_limits":{"five_hour":{"used_percentage":55,"resets_at":'$(( $(date +%s) + 7200 ))'}}}'

echo "Barre d'état installée."
echo "  lanceur   : $lanceur"
echo "  script    : $script"
echo "  relevés   : $releves (rtk : ${rtk:-absent, cherché dans le PATH à chaque relevé})"
echo "  réglages  : $reglages"
if [ -n "$sauvegarde" ]; then
	echo "  sauvegarde: $sauvegarde"
elif [ "$entree" != /dev/null ]; then
	echo "  (réglages déjà à jour : settings.json non réécrit)"
fi
echo
"$jq" '.statusLine' "$reglages"
echo
echo "Aperçu :"
"$script" <<<"$exemple"   # sans le lanceur : l'exemple n'entre pas dans les quotas partagés
echo
echo "Claude Code relit ses réglages tout seul : la barre change sans redémarrer."
