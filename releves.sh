#!/bin/sh
# Relevés lents de la barre d'état, faits en arrière-plan pour que la barre
# n'attende jamais : lancé par barre-etat.sh (détaché, setsid) quand l'un
# d'eux est dû, d'après releves.essai (« <rtk> <extras> », heures des
# derniers essais en secondes). Les résultats sont partagés entre les
# sessions, dans le dossier de ce script :
#   - rtk.json : économies de rtk (rtk gain), toutes les 30 s ;
#   - extras.json : usage supplémentaire (extra usage) du compte Claude,
#     toutes les 3 minutes, lu sur l'endpoint d'usage d'Anthropic (celui de
#     /usage) avec le jeton de connexion de Claude Code.
# Le jeton ne part que vers api.anthropic.com. Il passe à curl par l'entrée
# standard (-K -) et non en argument, donc il n'apparaît pas dans ps ; il
# n'est jamais affiché ni écrit ailleurs, ni renouvelé ici (Claude Code
# s'en charge). Un jeton expiré, une erreur réseau ou un refus (429) font
# échouer le relevé sans bruit : la barre garde le précédent, puis retire
# le segment au bout de 6 heures. Cet endpoint n'est pas documenté : s'il
# change, le segment disparaît de la même façon.
# Un essai raté (rtk ou réseau) compte comme un essai : pas de nouvel essai
# avant l'intervalle suivant.

# shellcheck disable=SC2016 # programmes jq entre apostrophes
ici=${0%/*}
# Chemins absolus écrits par install.sh : le PATH de Claude Code n'a pas
# forcément ceux du terminal (Homebrew…). rtk vide (absent à l'installation)
# ou disparu depuis : cherché dans le PATH.
jq=jq
rtk=rtk

# Une seule session relève à la fois. Un verrou de plus d'une minute vient
# d'un relevé interrompu (curl s'arrête au bout de 10 s) : il est repris.
verrou=$ici/releves.verrou
if ! mkdir "$verrou" 2>/dev/null; then
	[ -n "$(find "$verrou" -maxdepth 0 -mmin +1 2>/dev/null)" ] || exit 0
	rmdir "$verrou" 2>/dev/null
	mkdir "$verrou" 2>/dev/null || exit 0
fi
trap 'rmdir "$verrou" 2>/dev/null' EXIT

# Ce qui est dû, revu sous le verrou : une autre session vient peut-être de
# le faire. Heure dans le futur (horloge reculée) : dû aussi.
maintenant=$(date +%s)
essai_rtk=0 essai_extras=0
{ read -r essai_rtk essai_extras <"$ici/releves.essai"; } 2>/dev/null
# Zéro en tête refusé, comme dans barre-etat.sh (lu en octal).
case $essai_rtk in ''|*[!0-9]*|0?*|??????????????*) essai_rtk=0 ;; esac
case $essai_extras in ''|*[!0-9]*|0?*|??????????????*) essai_extras=0 ;; esac
est_du() { [ $((maintenant - $1)) -ge "$2" ] || [ "$1" -gt "$maintenant" ]; }
rtk_du=0 extras_du=0
est_du "$essai_rtk" 30 && rtk_du=1 essai_rtk=$maintenant
est_du "$essai_extras" 180 && extras_du=1 essai_extras=$maintenant
[ $rtk_du$extras_du != 00 ] || exit 0
# Heures des essais inscrites avant les relevés : les passages suivants de
# la barre ne relancent pas ce script pendant qu'il travaille.
# Remplacement atomique, comme pour chaque fichier partagé : une autre
# session ne lit jamais un fichier écrit à moitié. Rien d'écrit à la place
# de ce qui n'est pas un fichier ordinaire : mv y rangerait la copie.
ecrire() { # ecrire <fichier> <contenu>
	[ -f "$1" ] || [ ! -e "$1" ] || return 1
	{ printf '%s\n' "$2" >"$1.$$" && mv -f -- "$1.$$" "$1"; } 2>/dev/null && return
	rm -f -- "$1.$$"; return 1
}
# Heures non inscrites : pas de relevé, sans quoi chaque passage de la
# barre en relancerait un (rtk, réseau) chaque seconde.
ecrire "$ici/releves.essai" "$essai_rtk $essai_extras" || exit 0

if [ $rtk_du = 1 ]; then
	case $rtk in /*) [ -x "$rtk" ] ;; *) false ;; esac || rtk=$(command -v rtk 2>/dev/null) || rtk=
	if [ ! -x "$rtk" ]; then
		rm -f -- "$ici/rtk.json"   # rtk désinstallé : plus de segment
	else
		# Seuls les totaux sont gardés (rtk gain relit tout son historique).
		# Échec (base verrouillée…) : le relevé précédent reste.
		gain=$(timeout 10 "$rtk" gain --format json </dev/null 2>/dev/null) \
			&& gain=$(printf '%s' "$gain" | "$jq" -c --argjson vu "$maintenant" \
				'.summary | objects | {summary: {total_saved, avg_savings_pct}, vu: $vu}' 2>/dev/null) \
			&& [ -n "$gain" ] && ecrire "$ici/rtk.json" "$gain"
	fi
fi

if [ $extras_du = 1 ]; then
	identifiants=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json
	jeton=$("$jq" -r '.claudeAiOauth.accessToken | strings' "$identifiants" 2>/dev/null)
	# Caractères d'un jeton seulement : rien qui puisse fermer la chaîne de
	# la configuration de curl et y ajouter une option.
	case $jeton in ''|*[!A-Za-z0-9._~+/=-]*) exit 0 ;; esac
	reponse=$(printf 'header = "Authorization: Bearer %s"\n' "$jeton" \
		| curl -sf -m 10 -K - https://api.anthropic.com/api/oauth/usage \
			-H 'anthropic-beta: oauth-2025-04-20' -H 'User-Agent: barre-etat-claude' 2>/dev/null) || exit 0
	unset jeton
	# Seulement extra_usage et l'heure du relevé, jamais la réponse entière.
	# Une réponse sans la clé extra_usage (schéma changé) n'écrase pas le
	# relevé précédent ; extra_usage à null (désactivé) est gardé tel quel
	# et la barre retire alors le segment.
	extras=$(printf '%s' "$reponse" | "$jq" -c --argjson vu "$maintenant" \
		'select(type == "object" and has("extra_usage")) | {extra_usage, vu: $vu}' 2>/dev/null) \
		&& [ -n "$extras" ] && ecrire "$ici/extras.json" "$extras"
fi
exit 0
