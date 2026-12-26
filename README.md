# barre-etat-claude

Barre d'état (statusLine) pour la console Claude Code :

![La barre sous le prompt de Claude Code : projet, modèle, effort, contexte, cache, quotas, usage supplémentaire et rtk](docs/dans-claude-code.png)

En texte, avec tous ses segments :

```
mon-projet | Opus 5.5 | high | fast | █░░░░░░░░░ 49k / 1M 5% | cache → 11:42 | 5h ██░░░░░░░░ 11% → 10:30 | 7j █████░░░░░ 41% → dim. 13:00 | extra ██████░░░░ 57% reste 42,75 € | rtk −84k (31%)
```

| segment | contenu |
|---|---|
| projet | dossier du projet ouvert dans Claude Code |
| modèle, effort | modèle en cours ; niveau d'effort seul (`high`, `xhigh`…) s'il est réglable pour ce modèle |
| fast | fast mode actif (`/fast`), en cyan ; absent sinon |
| contexte | barre, tokens utilisés / taille de la fenêtre, pourcentage : les chiffres de `/context` (voir « Fenêtre de contexte ») |
| cache | cache de prompt : `cache → 11:42` en vert tant qu'il est chaud (heure d'expiration) ; `cache froid, 338k à réécrire` en jaune une fois expiré (la prochaine requête réécrit ces tokens en cache) |
| 5h, 7j | quotas de l'abonnement : barre, pourcentage, heure de remise à zéro ; mêmes valeurs dans toutes les sessions ouvertes (voir plus bas) |
| extra | usage supplémentaire (extra usage) du compte : part consommée de la limite mensuelle, puis ce qu'il reste ; absent s'il est désactivé ou sans limite mensuelle (voir « Relevés en arrière-plan ») |
| rtk | tokens retirés par [rtk](https://github.com/rtk-ai/rtk) des sorties de commandes, tous projets confondus, en vert, et leur part de ce que ces commandes auraient produit ; absent sans rtk |

Pas de coût de la session (retiré le 2026-11-10).

Couleurs des pourcentages : vert sous 50 %, jaune de 50 à 79 %, rouge à
partir de 80 %. Une case de barre par tranche de 10 % entamée. Les segments
sans donnée (quotas hors abonnement, contexte et cache avant la première
réponse, relevé trop ancien) ne s'affichent pas. Un champ au format inattendu (après une mise à
jour de Claude Code) retire seulement son segment, pas toute la barre.

![Cinq états de la barre : tout est calme, les quotas montent, le cache a expiré, fast mode, usage supplémentaire et rtk](docs/etats.png)

Les captures de cette page montrent la vraie barre sur des données inventées
(compte, projets, quotas et montants).

## Retour à la ligne

Claude Code coupe au bord du terminal une ligne de barre trop longue. La
barre passe donc à la ligne d'elle-même : les segments qui ne tiennent plus
vont sur la ligne suivante, entiers. Un segment plus large qu'une ligne
entière (nom de projet très long) est coupé aux espaces, sinon au caractère,
et sa couleur continue sur la ligne suivante. Sur un terminal de 60 colonnes :

```
mon-projet-au-nom-vraiment-tres-long | Opus 5.5 | high
fast | █░░░░░░░░░ 49k / 1M 5% | cache → 11:42
5h ██░░░░░░░░ 11% → 10:30
7j █████░░░░░ 41% → dim. 13:00
extra ██████░░░░ 57% reste 42,75 € | rtk −84k (31%)
```

![La barre repliée sur plusieurs lignes dans un terminal étroit](docs/terminal-etroit.png)

La largeur vient de `COLUMNS`, que Claude Code donne à la commande de la
barre, moins les 2 colonnes de marge de son pied de page de chaque côté.
Après un redimensionnement du terminal, Claude Code relance la barre de
lui-même, qui se replie à la nouvelle largeur en moins d'une seconde, même
avec `--rafraichissement 0`. Lancée hors de Claude Code sans `COLUMNS`
dans l'environnement, elle reste sur une ligne.

Limites : la largeur est comptée en caractères, alors qu'un caractère
chinois ou japonais, ou un emoji, en prend deux à l'écran (une ligne qui en
contient peut encore être coupée) ; un `padding` dans le bloc `statusLine`
de `settings.json` n'est pas déduit de la largeur.

## Fenêtre de contexte

Depuis Claude Code 2.1.336, le pourcentage du contexte se rapporte à la
fenêtre d'auto-compactage et non à celle du modèle : 400k par défaut pour les
modèles à 1M, sauf réglage par `/autocompact`. Avec 200k tokens, la barre
affiche donc `200k / 400k 50%`, comme `/context`, et `200k / 1M 20%` après
`/autocompact 1M`.

Claude Code ne donne pas la taille de cette fenêtre à la barre, qui la déduit
des tokens et du pourcentage. Elle est exacte dès 20k tokens pour les réglages
courants (100k, 200k, 400k, 500k, 1M) ; pour une autre taille, c'est la plus
ronde qui donne ce pourcentage. À 100 % d'une fenêtre plus petite que celle du
modèle, elle n'est plus déductible : seuls les tokens s'affichent.

## Prérequis

- Linux, Claude Code
- `jq` 1.6 ou plus récent (paquet `jq` de la distribution) ; la 1.6 écrit en
  anglais le jour de remise à zéro du quota 7j
- facultatifs : `curl` et une connexion à Claude par abonnement (segment
  extra), [rtk](https://github.com/rtk-ai/rtk) (segment rtk) ; sans eux,
  leur segment n'apparaît pas

Rien d'autre : un programme jq, un lanceur `sh` de quelques lignes et un
script `sh` de relevés.

## Installer

```sh
git clone https://github.com/totorock-91/barre-etat-claude.git
cd barre-etat-claude
./install.sh                         # barre relancée chaque seconde
./install.sh --rafraichissement 0    # seulement quand Claude Code change quelque chose
```

Ou, sans git, avec l'archive de la dernière
[release](https://github.com/totorock-91/barre-etat-claude/releases/latest) :
l'extraire, puis `./install.sh` dans son dossier.

L'installeur copie `barre-etat.jq`, son lanceur `barre-etat.sh` et
`releves.sh` dans `~/.local/share/barre-etat-claude/`
et règle le bloc `statusLine` de `~/.claude/settings.json` sans toucher au
reste du fichier (sauvegarde `settings.json.bak-barre-etat-<date>` à côté,
seulement quand il le modifie). Dans ce bloc, les réglages d'affichage
(`padding`, `hideVimModeIndicator`) sont gardés.
La statusLine précédente est gardée pour la désinstallation. Relançable pour
mettre à jour ; elle retire les restes des versions précédentes
(`bilan-rtk.txt`, `extras.sh`). La copie appelle le jq et le rtk trouvés
dans le `PATH` au moment de l'installation, par leur chemin absolu : si jq
change d'emplacement (autre paquet, linuxbrew), relancer `./install.sh` ;
un rtk installé ou déplacé après coup est cherché dans le `PATH` de
Claude Code.
`XDG_DATA_HOME` (s'il est
absolu, comme le veut la norme XDG) et `CLAUDE_CONFIG_DIR` sont respectés ;
un `settings.json` en lien symbolique (dotfiles) reste un lien, même cassé.

Claude Code relit ses réglages tout seul : pas besoin de le redémarrer.

## Quotas partagés entre sessions

Claude Code n'apprend les quotas que par les réponses de l'API à son propre
processus : un terminal inactif garde le pourcentage de sa dernière réponse.
Le lanceur met en commun, dans `~/.local/share/barre-etat-claude/quotas.json`,
la lecture la plus récente, même si elle est plus basse : un reset de limite
(5 h, hebdomadaire ou Fable) rend de l'usage sans changer l'heure de remise
à zéro. Pour dater les lectures, le fichier garde le dernier relevé de chaque
processus Claude Code (32 au plus, repérés par leur PID) : une lecture qui a
changé depuis le passage précédent vient d'arriver ; une lecture jamais vue
changer compte pour l'heure de démarrage de sa session. Une fenêtre qui se
termine plus tard remplace une fenêtre close. Le fichier n'est réécrit que
lorsqu'une lecture change, qu'une session apparaît ou qu'une fenêtre se
ferme. Une heure de remise à zéro à plus de 8 jours est tenue pour
aberrante : ni affichée ni partagée.

Limites : l'usage fait ailleurs (claude.ai, une autre machine), reset
compris, n'apparaît qu'à la réponse suivante d'une des sessions ; juste
après une mise à jour depuis une version qui ne datait pas les lectures (ou
après la suppression de `quotas.json`), une valeur ancienne peut rester
affichée jusqu'à la réponse suivante d'une session ; si la barre est lancée
par un shell qui reste entre Claude Code et le lanceur (repéré par
`/proc/<PID>/comm`), les lectures ne sont pas datées et la plus haute reste,
comme avant (un reset n'apparaît qu'à la fin de la fenêtre) ; une session
sans quotas d'abonnement (clé d'API, passerelle Claude) n'en affiche pas, et la limite
de dépense d'une passerelle (`spend_limit`) n'est pas affichée ; deux
comptes d'abonnement différents utilisés sur la machine en même temps se
mélangent, et après un changement de compte, une fenêtre de l'ancien compte
qui se termine plus tard peut rester affichée jusqu'à sa fin (jusqu'à
7 jours) : après un changement de compte, supprimer `quotas.json`.

## Relevés en arrière-plan (extra, rtk)

Deux segments viennent de relevés trop lents pour chaque passage de la
barre : `rtk gain` prend de 30 à 60 ms selon son historique, et l'usage
supplémentaire demande une requête réseau. Le lanceur lance `releves.sh` en arrière-plan, détaché,
quand l'un d'eux est dû (rtk toutes les 30 s, extra toutes les 3 minutes,
pour toutes les sessions à la fois) et affiche les derniers relevés,
`rtk.json` et `extras.json`, sans jamais les attendre. Un relevé qui échoue
garde le précédent ; un relevé trop ancien (plus d'une heure pour rtk, de
6 heures pour extra) retire son segment.

L'usage supplémentaire n'est pas dans les données que Claude Code passe à
la barre. `releves.sh` le lit sur l'endpoint d'usage d'Anthropic (celui de
`/usage`, non documenté) avec le jeton de connexion de Claude Code
(`~/.claude/.credentials.json`). Le jeton ne part que vers
`api.anthropic.com`, passe à curl par l'entrée standard (jamais en
argument, donc absent de `ps`), n'est ni écrit ailleurs, ni affiché, ni
renouvelé (Claude Code s'en charge). Seul `extra_usage` est gardé. Si le
segment extra disparaît, vérifier d'abord que l'endpoint répond toujours.

## Désinstaller

```sh
./uninstall.sh
```

Rétablit la statusLine d'avant l'installation (ou retire le bloc s'il n'y en
avait pas) et supprime `~/.local/share/barre-etat-claude/` (quotas partagés
et relevés compris). Si la statusLine
a été remplacée entre-temps par une autre, elle est laissée telle quelle.

## Rafraîchissement

Claude Code relance la barre de lui-même après chaque réponse et à chaque
changement de modèle, d'effort, de mode ou de largeur du terminal, ainsi
qu'à l'heure de remise à zéro des quotas et à l'expiration du cache.
`refreshInterval` (1 s par défaut ici) ajoute un passage régulier, utile
pour suivre les quotas pendant le travail des sous-agents et pour qu'un
terminal inactif reprenne les quotas des autres sessions. Chaque passage
lance `sh` et jq (environ 10 ms) ; `releves.sh` s'y ajoute en
arrière-plan toutes les 30 s.

## Développement

| fichier | rôle | dans l'archive |
|---|---|---|
| `barre-etat.jq` | programme de la barre | oui |
| `barre-etat.sh` | lanceur : quotas partagés entre les sessions, lancement des relevés | oui |
| `releves.sh` | relevés en arrière-plan : `rtk gain`, usage supplémentaire | oui |
| `install.sh`, `uninstall.sh` | installation, désinstallation | oui |
| `README.md` | ce fichier : documentation, état, historique et choix du projet (seul `.md` du dépôt) | oui |
| `LICENSE` | licence MIT | oui |
| `docs/` | captures d'écran de ce fichier | non |
| `tests.sh` | recette, 137 cas : barre sur des entrées types, installeur, désinstalleur, lanceur et relevés dans un bac à sable (`HOME`, `CLAUDE_CONFIG_DIR`, `XDG_DATA_HOME` temporaires, faux `rtk` et faux `curl`) ; ni la vraie configuration ni le vrai jeton ne sont touchés, aucune requête réseau | non |
| `archive.sh [dossier]` | archive distribuable `barre-etat-claude-AAAA.MM.JJ.tar.gz` et sa somme `.sha256`, dans `dist/` (ignoré par git) ou le dossier donné ; refus si un fichier archivé diffère du dernier commit ou si la recette échoue ; jamais d'écrasement (suffixe `-HHMM` pour une deuxième archive du jour) | non |
| `.github/workflows/recette.yml` | CI GitHub, à chaque PR et envoi sur `main` : recette sur jq 1.6, 1.7.1 et 1.8.2 (Ubuntu, `sh` = `dash`), shellcheck 0.12.0 ; actions et binaires figés par leur empreinte | non |

```sh
./tests.sh                                   # « 137 OK, 0 KO », code 0 (locale UTF-8, gawk et outils GNU requis)
PATH=/dossier/avec/un/autre/jq:$PATH ./tests.sh   # recette sur une autre version de jq
./archive.sh                                 # l'archive du jour, dans dist/
git bundle create barre-etat-claude-depot.bundle --all   # dépôt complet, historique compris
```

## État du projet

Revue totale du 2026-12-26, sur Claude Code 2.1.358 et jq 1.8.2 :

| point | constat |
|---|---|
| défauts corrigés | une heure de remise à zéro aberrante (des millisecondes, par exemple), reçue une seule fois, figeait son quota dans toutes les sessions jusqu'à la suppression de `quotas.json` ; une installation dont le dernier essai échouait laissait un mélange de deux versions ; lancée en root, la recette comptait 2 KO à tort |
| recette | 137 OK, 0 KO sur jq 1.6, 1.7.1 et 1.8.2, et en conteneur, en root, avec `dash` et jq 1.7 (Debian 13) ; les quatre cas des deux premiers défauts échouent bien sur l'ancien code |
| essai réel | Claude Code 2.1.358 dans un bac à sable sans réseau (faux compte, fausse API) : contexte égal à `/context`, 5h, 7j et extra à `/usage` ; quotas, reset et heure aberrante suivis dans deux sessions ; 3 largeurs de terminal ; installation, puis désinstallation pendant les sessions |
| Alpine (BusyBox) | installation, barre et désinstallation essayées à la main ; la recette, elle, demande les outils GNU |
| shellcheck 0.12.0 | rien à signaler ; faux positifs et avis voulus annotés dans les scripts |
| coût d'un passage | 10 ms (47 ms pour la version du 2026-12-10, qui lançait `rtk gain` à chaque passage) |
| défauts ouverts | aucun |
| versions | une étiquette git et une release GitHub par version, à sa date (`2026.12.26`) ; le dépôt commence à la `2026.12.23` |

À vérifier à l'œil de temps en temps : 5h, 7j et extra comparés à
`/usage`, le contexte à `/context`. Ne pas modifier la copie installée :
changer le dépôt, puis `./install.sh`.

## Historique

| date | changement |
|---|---|
| 2026-10-02 | création : projet, modèle, effort, contexte (barre, tokens / taille, %), quotas 5h et 7j avec heure de remise à zéro, couleurs par seuil, coût ; projet indépendant (ni branche git, ni batmonitor) ; une case de barre dès 1 % |
| 2026-10-03 | un seul processus jq ; `install.sh`, `uninstall.sh`, `archive.sh`, recette `tests.sh` ; segments cache de prompt et fast mode |
| 2026-10-16 | tokens arrondis (1M et non 1000k) ; chaque segment isolé (un champ inattendu ne vide plus la barre) ; `settings.json` en lien symbolique gardé ; `padding` et `hideVimModeIndicator` gardés ; `XDG_DATA_HOME` relatif ignoré ; modèle et effort non textuels ignorés ; archive liée à un commit |
| 2026-10-19 | quotas 5h / 7j partagés entre les sessions (lanceur `barre-etat.sh`, `quotas.json`) ; `settings.json` à plusieurs valeurs refusé ; statusLine précédente abîmée traitée ; `archive.sh [dossier]` |
| 2026-10-25 → 11-09 | segment de gain de RTK (`rtk gain`), puis bilan gardé 30 s pour toutes les sessions |
| 2026-11-10 | retour à la ligne à la largeur du terminal (`COLUMNS`) ; segments RTK et coût retirés ; effort sans le mot « effort » |
| 2026-11-21 | Claude Code 2.1.330 : `COLUMNS` terminée par un saut de ligne, passerelle (`spend_limit`) sans quotas partagés, `quotas.json` qui n'est pas un fichier ordinaire, archive sans écrasement ; installeur et désinstalleur menés à terme malgré un dossier à la place d'un fichier |
| 2026-11-22 | `CDPATH` neutralisé ; jq appelé par son chemin absolu, même trouvé par une entrée relative du `PATH` ; auto-essais de l'installeur lancés depuis `/` ; changement de compte documenté |
| 2026-11-28 | Claude Code 2.1.332 et ses resets de limite : l'usage peut baisser sans que l'heure de remise à zéro change ; lectures datées par processus, la plus récente gagne même plus basse ; pas de datation quand un shell reste entre Claude Code et le lanceur ; recette lisible par jq 1.6 et 1.7.1 |
| 2026-11-29 | revue totale sans défaut nouveau ; `README.md` et le journal des opérations (`HISTORIQUE.md`, 3 900 lignes) fusionnés dans ce seul fichier |
| 2026-12-10 | segments extra (usage supplémentaire, lu par `extras.sh` sur l'endpoint d'usage, toutes les 3 minutes) et rtk (`rtk gain` à chaque passage) ajoutés directement dans la copie installée, hors du dépôt |
| 2026-12-20 | revue totale : ces ajouts rapatriés dans le dépôt ; `releves.sh` remplace `extras.sh` et relève aussi rtk, en arrière-plan (passage de 47 à 11 ms) ; jeton filtré avant d'entrer dans la configuration de curl ; fichiers partagés écrits seulement à la place d'un fichier ordinaire ; installeur sans relevé, désinstalleur qui attend la fin d'un relevé en cours ; recette cloisonnée (`HOME`, faux `curl` et `rtk`), 128 cas |
| 2026-12-23 | `releves.essai` avec un zéro en tête ne vide plus la barre ; recette de 129 cas, repassée sur jq 1.6 et 1.7 et sous `dash` ; publication sur GitHub, licence MIT |
| 2026-12-25 | contexte : taille de la fenêtre d'auto-compactage, celle du pourcentage depuis Claude Code 2.1.336, au lieu de celle du modèle ; lecture de quota datée dans le futur (horloge reculée) traitée comme sans date ; recette de 133 cas |
| 2026-12-26 | quotas : heure de remise à zéro à plus de 8 jours ni affichée ni partagée ; installeur : les trois fichiers essayés avant d'en poser un seul ; recette de 137 cas, valable aussi en root ; CI GitHub (recette sur trois versions de jq, shellcheck) |

## Choix écartés

Notés pour ne pas être rediscutés à chaque revue.

**Affichage.**

- Heures relatives (« dans 2 h ») pour les quotas et le cache : figées si
  le rafraîchissement est coupé ; l'heure absolue reste juste.
- Taux de lecture du cache, TTL, `fast off` permanent : bruit, ou un
  pourcentage de plus qui se confondrait avec ceux qui mesurent une
  consommation.
- Contexte rapporté à la fenêtre entière du modèle (`200k / 1M 20%`) : la
  barre resterait verte juste avant un auto-compactage, et contredirait
  `/context`.
- Taille de la fenêtre d'auto-compactage lue dans les réglages : elle dépend
  aussi d'une variable, d'une option de lancement et d'un réglage par défaut
  choisi par Anthropic ; le pourcentage reçu la donne sans rien relire.
- Largeur exacte des caractères larges (CJK, emoji), déduction du
  `padding` : table Unicode ou lecture des réglages pour un cas absent ;
  limites écrites plus haut.
- Champs de l'entrée non affichés (`spend_limit`, `session_name`, `vim`,
  `pr`…) : non demandés.

**Quotas partagés.**

- Lire aussi 5h et 7j sur l'endpoint d'usage, comme l'usage
  supplémentaire : un champ documenté de Claude Code vaut mieux qu'un
  endpoint non documenté ; celui-ci ne sert qu'à ce que l'entrée ne donne
  pas.
- `session_id` comme clé des relevés : `/clear` et `/resume` en changent
  sans changer de processus.
- « Une lecture beaucoup plus basse est un reset » (règle de Claude Code) :
  une session restée inactive passerait aussi pour un reset ; un reset
  Fable rend moins de la moitié.
- Relevés retirés par ancienneté : un processus inactif serait relevé à
  nouveau et ferait réécrire le fichier ; plafond de 32 à la place.
- Heure de démarrage du processus jointe au PID (contre la réutilisation
  d'un PID après un redémarrage) : seul cas faussé, une première lecture
  exactement égale à celle d'avant le redémarrage et plus basse que la
  lecture partagée ; corrigé au point d'usage suivant.
- Séparer les comptes : l'entrée ne dit pas quel compte est connecté ;
  relire `~/.claude.json` (plus de 200 Ko, format interne) à chaque
  passage coûterait plusieurs ms.
- `$XDG_RUNTIME_DIR` pour `quotas.json` : la recette devrait aussi le
  détourner ; le dossier suit déjà `XDG_DATA_HOME`.

**Performance.**

- Binaire compilé (C, Rust) : à compiler sur chaque machine ; le passage
  coûte surtout le démarrage de `sh` et de jq.
- `rtk gain` à chaque passage (version du 2026-12-10) : 28 ms de plus par
  passage et par session, coût qui croît avec l'historique de rtk ; relevé
  toutes les 30 s en arrière-plan à la place.
- Usage supplémentaire relevé plus souvent que toutes les 3 minutes :
  requêtes inutiles vers un endpoint non documenté, qui peut refuser
  (429).
- `#!/usr/bin/env -S jq -rf` dans la copie installée : un `exec` de plus ;
  l'installeur écrit le chemin absolu de jq.
- `refreshInterval` plus long, ou 0 par défaut : le passage de chaque
  seconde sert aux quotas pendant le travail des sous-agents et au partage
  entre terminaux ; `--rafraichissement N` reste disponible.

**Installation et outillage.**

- Supprimer d'office (`rm -rf`) un dossier qui porte un nom de la barre :
  son contenu n'est pas à elle.
- Retirer la suppression de `bilan-rtk.txt` et d'`extras.sh` : gardée pour
  une installation ancienne jamais mise à jour.
- `tests.sh` et `archive.sh` dans l'archive : outils de développement.

## Licence

MIT, voir `LICENSE`.
