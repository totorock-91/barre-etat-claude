#!/bin/sh
# Lanceur de la barre d'état : barre-etat.jq (à côté de ce fichier), avec
# les quotas 5h / 7j mis en commun entre les sessions de Claude Code dans
# quotas.json. Chaque session ne les apprend que par ses propres réponses
# de l'API ; toutes affichent ainsi la lecture la plus récente.
# barre-etat.jq rend la barre, puis sur sa dernière ligne les quotas à
# enregistrer, ou null si quotas.json est déjà à jour (cas courant : aucune
# écriture).
# PPID : le processus Claude Code qui lance ce lanceur (sh -c exécute la
# commande à sa place). Ses quotas sont propres à ce processus ; les voir
# changer d'un passage à l'autre, c'est savoir qu'ils viennent d'arriver.
# Un shell pour parent (sh qui ne cède pas sa place, commande enveloppée) en
# donnerait un neuf à chaque passage : un relevé de plus et une réécriture
# de quotas.json chaque seconde. Pas de pid alors : la barre reprend la
# règle d'avant (la plus haute). Sans /proc, PPID tel quel.
# Relevés lents (économies de rtk, usage supplémentaire du compte) :
# releves.sh, lancé en arrière-plan et détaché (setsid : Claude Code peut
# interrompre ce lanceur, pas le relevé) quand l'un d'eux est dû, d'après
# releves.essai. La barre affiche les derniers, rtk.json et extras.json,
# sans jamais attendre ni rtk ni le réseau.

ici=${0%/*}
# Fichiers partagés lus par jq : fichiers ordinaires seulement. jq échoue
# sur un dossier (barre vide) et resterait bloqué sur un tube nommé.
lisible() { [ -f "$1" ] && [ -r "$1" ]; }
partage=$ici/quotas.json
lu=$partage
lisible "$lu" || lu=/dev/null
rtk=$ici/rtk.json
lisible "$rtk" || rtk=/dev/null
extras=$ici/extras.json
lisible "$extras" || extras=/dev/null
processus=$PPID
if [ -r "/proc/$PPID/comm" ] && { read -r nom <"/proc/$PPID/comm"; } 2>/dev/null; then
	case $nom in
		sh|dash|bash|ash|busybox|zsh|ksh|ksh93|mksh|lksh|oksh|posh|yash|fish) processus= ;;
	esac
fi
# Relevé dû : rtk toutes les 30 s, usage supplémentaire toutes les 3 min
# (mêmes règles que releves.sh, qui les revoit sous son verrou). L'heure
# vient de bash (EPOCHSECONDS) sans processus de plus ; date ailleurs.
# shellcheck disable=SC3028 # EPOCHSECONDS absent hors de bash : date prend le relais
maintenant=${EPOCHSECONDS:-$(date +%s)}
essai_rtk=0 essai_extras=0
{ read -r essai_rtk essai_extras <"$ici/releves.essai"; } 2>/dev/null
# Zéro en tête refusé : lu en octal, « 08 » est une erreur de calcul qui
# arrête le shell (barre vide à chaque passage).
case $essai_rtk in ''|*[!0-9]*|0?*|??????????????*) essai_rtk=0 ;; esac
case $essai_extras in ''|*[!0-9]*|0?*|??????????????*) essai_extras=0 ;; esac
# releves.essai qui n'est pas un fichier ordinaire : illisible, il ferait
# lancer releves.sh à chaque passage (qui ne relève rien sans l'écrire).
if { [ $((maintenant - essai_rtk)) -ge 30 ] || [ $((maintenant - essai_extras)) -ge 180 ] \
	|| [ "$essai_rtk" -gt "$maintenant" ] || [ "$essai_extras" -gt "$maintenant" ]; } \
	&& { [ -f "$ici/releves.essai" ] || [ ! -e "$ici/releves.essai" ]; }; then
	{ setsid -f "$ici/releves.sh" || "$ici/releves.sh"; } </dev/null >/dev/null 2>&1 &
fi
sortie=$("$ici/barre-etat.jq" --rawfile partage "$lu" --arg processus "$processus" \
	--rawfile rtk "$rtk" --rawfile extras "$extras") || exit
nl='
'
printf '%s\n' "${sortie%"$nl"*}"
etat=${sortie##*"$nl"}
case $etat in
	'{'*)
		# Remplacement atomique : une autre session ne lit jamais un fichier
		# à moitié écrit. Un échec d'écriture laisse la barre intacte. Rien
		# d'écrit si quotas.json existe sans être un fichier ordinaire : mv
		# rangerait la copie dans un dossier, une de plus à chaque passage.
		if [ -f "$partage" ] || [ ! -e "$partage" ]; then
			tmp=$partage.$$
			{ printf '%s\n' "$etat" >"$tmp" && mv -f -- "$tmp" "$partage"; } 2>/dev/null || rm -f -- "$tmp"
		fi
		;;
esac
