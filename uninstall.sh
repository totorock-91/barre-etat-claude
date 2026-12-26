#!/bin/bash
# Désinstalle la barre d'état posée par install.sh.
#   - rétablit la statusLine d'avant l'installation (ou retire le bloc s'il
#     n'y en avait pas), seulement si la statusLine actuelle est celle-ci ;
#   - supprime ${XDG_DATA_HOME:-~/.local/share}/barre-etat-claude/ (relevés
#     et quotas partagés compris).
# Le reste de settings.json n'est pas touché ; les sauvegardes
# settings.json.bak-barre-etat-* laissées par install.sh sont conservées.

# shellcheck disable=SC2016 # programmes jq entre apostrophes
set -euo pipefail

case ${1-} in
	'') ;;
	-h|--aide|--help) echo "Usage : ./uninstall.sh"; exit 0 ;;
	*) echo "Option inconnue : $1 (usage : ./uninstall.sh)" >&2; exit 2 ;;
esac

config_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
reglages=$config_dir/settings.json
# Même dossier que install.sh : XDG_DATA_HOME relatif ignoré (norme XDG).
case ${XDG_DATA_HOME-} in /*) data_home=$XDG_DATA_HOME ;; *) data_home=$HOME/.local/share ;; esac
dest=$data_home/barre-etat-claude
script=$dest/barre-etat.jq
lanceur=$dest/barre-etat.sh
releves=$dest/releves.sh
quotas=$dest/quotas.json   # quotas partagés, écrits par le lanceur
# Écrits par releves.sh : derniers relevés, heures des essais, verrou.
rtk=$dest/rtk.json
extras=$dest/extras.json
essai=$dest/releves.essai
verrou=$dest/releves.verrou
bilan=$dest/bilan-rtk.txt   # bilan de RTK, écrit par le lanceur jusqu'au 2026-11-10
# Relevé de l'usage supplémentaire du 2026-12-10, remplacé par releves.sh.
ancien_extras=$dest/extras.sh
ancien_essai=$dest/extras.essai
ancien_verrou=$dest/extras.verrou
precedente=$dest/statusline-precedente.json
motif='barre-etat-claude/barre-etat\.(jq|sh)'"'"'?$'   # même motif que install.sh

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

# Exécutable du PATH, comme install.sh : command -v rendrait le nom d'une
# fonction jq exportée.
jq=$(type -P jq) || erreur "jq est requis pour modifier $reglages sans l'abîmer."

# --- Réglages de Claude Code ----------------------------------------------
if [ ! -e "$reglages" ]; then
	echo "Pas de $reglages : aucun réglage à retirer."
else
	reglages=$(readlink -f -- "$reglages")
	# Un seul objet, comme dans install.sh : à plusieurs valeurs, jq -e ne
	# jugerait que la dernière, et les fichiers seraient supprimés alors
	# qu'une valeur pointe encore dessus.
	"$jq" -se 'length == 1 and (.[0] | type == "object")' "$reglages" >/dev/null 2>&1 \
		|| erreur "$reglages n'est pas un objet JSON valide : rien n'a été modifié."

	if ! "$jq" -e --arg m "$motif" '.statusLine.command? // "" | test($m)' "$reglages" >/dev/null; then
		echo "La statusLine actuelle n'est pas cette barre : laissée telle quelle."
		"$jq" '.statusLine' "$reglages"
	else
		ancienne=null
		# Une seule valeur, objet ou null ; sinon (fichier abîmé) le bloc est
		# retiré. Lu en entier (-s) : deux valeurs feraient échouer --argjson.
		if [ -s "$precedente" ] && "$jq" -se 'length == 1 and (.[0] | type == "object" or . == null)' "$precedente" >/dev/null 2>&1; then
			ancienne=$(cat -- "$precedente")
		fi
		sauvegarder
		tmp=$(mktemp "$reglages.XXXXXX")
		trap 'rm -f -- "$tmp"' EXIT
		cp -p -- "$reglages" "$tmp"
		"$jq" --argjson a "$ancienne" 'if $a == null then del(.statusLine) else .statusLine = $a end' \
			"$reglages" >"$tmp"
		mv -f -- "$tmp" "$reglages"
		trap - EXIT

		cmp -s <("$jq" 'del(.statusLine)' "$sauvegarde") <("$jq" 'del(.statusLine)' "$reglages") \
			|| erreur "le reste de $reglages a changé ; sauvegarde intacte : $sauvegarde"
		if [ "$ancienne" = null ]; then
			echo "statusLine retirée de $reglages."
		else
			echo "statusLine d'avant l'installation rétablie dans $reglages :"
			"$jq" '.statusLine' "$reglages"
		fi
		echo "  sauvegarde: $sauvegarde"
	fi
fi

# --- Fichiers installés ---------------------------------------------------
if [ -d "$dest" ]; then
	# Relevé en cours (verrou de moins d'une minute) : attendu, 15 s au plus
	# (curl s'arrête au bout de 10 s), sans quoi il réécrirait ses fichiers
	# après leur suppression et le dossier resterait.
	for _ in $(seq 75); do
		[ -d "$verrou" ] && [ -z "$(find "$verrou" -maxdepth 0 -mmin +1 2>/dev/null)" ] || break
		sleep 0.2
	done
	# <fichier>.<pid> : écriture interrompue (lanceur, releves.sh).
	# Un dossier portant un de ces noms n'est pas un fichier de la barre :
	# laissé en place (rm échouerait et arrêterait la désinstallation) ;
	# seuls les verrous, dossiers vides, sont retirés.
	for f in "$script" "$lanceur" "$releves" "$quotas" "$quotas".* "$rtk" "$rtk".* \
		"$extras" "$extras".* "$essai" "$essai".* "$bilan" "$bilan".* "$precedente" \
		"$ancien_extras" "$ancien_essai"; do
		if [ ! -d "$f" ] || [ -L "$f" ]; then rm -f -- "$f"; fi
	done
	rmdir -- "$verrou" "$ancien_verrou" 2>/dev/null || true
	if rmdir -- "$dest" 2>/dev/null; then
		echo "$dest supprimé."
	else
		echo "Fichiers de la barre retirés ; $dest contient d'autres fichiers : dossier laissé en place."
	fi
else
	echo "Rien d'installé dans $dest."
fi
