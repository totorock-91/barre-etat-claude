#!/bin/bash
# Construit l'archive distribuable dans dist/ (ou dans le dossier donné) :
#   barre-etat-claude-AAAA.MM.JJ.tar.gz (+ .sha256)
# Jamais d'écrasement : si ce nom est déjà pris (deuxième archive du jour),
# barre-etat-claude-AAAA.MM.JJ-HHMM ; s'il l'est aussi, refus.
# Contenu : barre-etat.jq, barre-etat.sh, releves.sh, install.sh,
# uninstall.sh, README.md, LICENSE, tels qu'au dernier commit (refus s'ils ont changé depuis),
# après passage de tests.sh. tests.sh et archive.sh (outils de
# développement) restent hors de l'archive.
# Usage : ./archive.sh [dossier]

set -euo pipefail
# CDPATH exporté : cd irait d'abord dans un dossier du même nom trouvé par
# CDPATH (archive écrite ailleurs) et ajouterait son chemin à celui de pwd.
unset CDPATH

case ${1-} in
	-h|--aide|--help) echo "Usage : ./archive.sh [dossier]   (défaut : dist/ du projet)"; exit 0 ;;
	-*) echo "Option inconnue : $1 (usage : ./archive.sh [dossier])" >&2; exit 2 ;;
esac
[ $# -le 1 ] || { echo "Usage : ./archive.sh [dossier]" >&2; exit 2; }
racine=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
destination=${1:-$racine/dist}
fichiers=(barre-etat.jq barre-etat.sh releves.sh install.sh uninstall.sh README.md LICENSE)

# Vérifications d'abord : un refus ne laisse pas de dossier de destination
# vide derrière lui.
for f in "${fichiers[@]}"; do
	[ -f "$racine/$f" ] || { echo "Erreur : $f manquant." >&2; exit 1; }
done
# Une archive doit correspondre à un commit : fichiers archivés modifiés,
# indexés ou non suivis → refus.
commit="hors dépôt git"
if git -C "$racine" rev-parse -q --verify HEAD >/dev/null 2>&1; then
	ecarts=$(git -C "$racine" status --porcelain -- "${fichiers[@]}")
	if [ -n "$ecarts" ]; then
		echo "$ecarts" >&2
		echo "Erreur : fichiers archivés différents du dernier commit ; committer d'abord." >&2
		exit 1
	fi
	commit=$(git -C "$racine" log -1 --format='%h %s')
fi
bash -n "$racine/install.sh" && bash -n "$racine/uninstall.sh"
# Pas d'archive si la recette échoue.
if ! sortie=$("$racine/tests.sh" 2>&1); then
	grep -v '^OK ' <<<"$sortie" >&2
	echo "Erreur : tests.sh échoue, archive non construite." >&2
	exit 1
fi
echo "tests.sh : ${sortie##*$'\n'}"

# Nom libre : la date, sinon la date et l'heure (une seule lecture de
# l'horloge : pas de jour décalé à minuit).
horodatage=$(date +%Y.%m.%d-%H%M)
destination=$(mkdir -p -- "$destination" && cd -- "$destination" && pwd)   # affiché en chemin absolu
pris() { [ -e "$destination/$1.tar.gz" ] || [ -e "$destination/$1.tar.gz.sha256" ]; }
nom=barre-etat-claude-${horodatage%-*}
if pris "$nom"; then
	nom=barre-etat-claude-$horodatage
	if pris "$nom"; then
		echo "Erreur : $destination/$nom.tar.gz existe déjà ; rien n'a été écrasé." >&2
		exit 1
	fi
fi

tmp=$(mktemp -d)
crees=()
fini=0
# En cas d'échec, seuls les fichiers créés par ce passage sont retirés.
trap 'rm -rf -- "$tmp"; [ "$fini" = 1 ] || rm -f -- ${crees[@]+"${crees[@]}"}' EXIT
mkdir -- "$tmp/$nom"
for f in "${fichiers[@]}"; do cp -- "$racine/$f" "$tmp/$nom/"; done
chmod 755 "$tmp/$nom/barre-etat.jq" "$tmp/$nom/barre-etat.sh" "$tmp/$nom/releves.sh" "$tmp/$nom/install.sh" "$tmp/$nom/uninstall.sh"
chmod 644 "$tmp/$nom/README.md" "$tmp/$nom/LICENSE"

# Création exclusive (noclobber) : un fichier apparu depuis le choix du nom
# n'est pas écrasé.
for f in "$destination/$nom.tar.gz" "$destination/$nom.tar.gz.sha256"; do
	if ! (set -C; : >"$f") 2>/dev/null; then
		echo "Erreur : impossible de créer $f (existe déjà, ou dossier non inscriptible) ; rien n'a été écrasé." >&2
		exit 1
	fi
	crees+=("$f")
done
tar --owner=0 --group=0 --numeric-owner --sort=name \
	-C "$tmp" -czf "$destination/$nom.tar.gz" "$nom"
(cd -- "$destination" && sha256sum "$nom.tar.gz" >"$nom.tar.gz.sha256")
fini=1

echo "$destination/$nom.tar.gz (commit $commit)"
tar -tvzf "$destination/$nom.tar.gz"
cat "$destination/$nom.tar.gz.sha256"
