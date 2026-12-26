#!/usr/bin/env -S jq -rf
# Barre d'état de Claude Code :
#   projet | modèle | effort | fast | contexte | cache | 5h | 7j | extra | rtk
# Claude Code passe un document JSON sur stdin ; relancée chaque seconde
# (statusLine.refreshInterval dans ~/.claude/settings.json) par
# barre-etat.sh, qui lui passe les quotas partagés (--rawfile partage), le
# pid du processus Claude Code (--arg processus) et les derniers relevés de
# releves.sh (--rawfile rtk, --rawfile extras), et enregistre les quotas
# qu'elle rend sur sa dernière ligne. Lancée seule, elle affiche les quotas
# de la session, sans partage, ni extra ni rtk. Repliée sur plusieurs
# lignes à la largeur du terminal (COLUMNS, que Claude Code lui donne) ;
# sans COLUMNS, une ligne.
# jq >= 1.6, ni bash ni date. Les heures suivent la locale et le fuseau de
# la session (strflocaltime). L'installeur remplace la ligne #! par le
# chemin absolu de jq, ce qui évite le passage par env.

# Seuils pris après arrondi : 999 600 donne 1M (et non 1000k), 999,6 donne 1k.
def tk: if . >= 999500 then "\((. / 100000 | round) / 10)M"
        elif . >= 999.5 then "\(. / 1000 | round)k" else "\(round)" end;
def pct: [[round, 0] | max, 100] | min;
# Vert sous 50 %, jaune de 50 à 79 %, rouge à partir de 80 %.
def couleur: if . >= 80 then "31" elif . >= 50 then "33" else "32" end;
def en($code): "\u001b[\($code)m\(.)\u001b[0m";
def teinte($p): en($p | couleur);
# Une case par tranche de 10 % entamée : une case dès 1 %, pleine dès 91 %.
def barre: . as $p | (. / 10 | ceil) as $f
  | (([range($f)] | map("█") | join("")) | teinte($p))
    + "\u001b[90m" + ([range(10 - $f)] | map("░") | join("")) + "\u001b[0m";
# Fenêtre de contexte affichée : celle dont $p est le pourcentage. Depuis
# Claude Code 2.1.336, used_percentage se rapporte, comme /context, à la
# fenêtre d'auto-compactage (400k par défaut sur les modèles à 1M). L'entrée
# n'en donne pas la taille, et context_window_size reste celle du modèle :
# affichées ensemble, elles se contredisaient (« 200k / 1M 50% »). Si $p est
# bien ce que font $u tokens sur $s, c'est $s ; sinon la plus ronde des
# tailles qui donnent $p. À 100 %, pourcentage plafonné, rien ne la donne.
def fenetre($u; $p; $s):
  if $s == null or $u == null or $p - ([$u * 100 / $s, 100] | min) < 0.51 then $s
  elif $p < 100 then
    first((100000, 50000, 10000, 5000, 1000) as $pas
      | (($u * 100 / ($p + 0.5) / $pas | floor) + 1) * $pas
      | select(. * ($p - 0.5) <= $u * 100)) // null
  else null end;
# Heure de remise à zéro crédible : à 8 jours au plus (la plus longue fenêtre
# en fait 7). Au-delà (format changé, des millisecondes par exemple), elle
# n'est ni affichée ni partagée : la fenêtre qui finit le plus tard
# l'emporte, elle resterait dans quotas.json devant toutes les suivantes.
def credible($maintenant): type == "number" and . <= $maintenant + 691200;
# Fenêtre de quota. Passé l'heure de remise à zéro, le pourcentage reçu est
# celui de la fenêtre close : la barre repart de 0 jusqu'à la réponse
# suivante de l'API (Claude Code relance la barre à cette heure-là).
def limite($nom; $format; $maintenant):
  select(type == "object" and (.used_percentage | type) == "number")
  | (.resets_at | if credible($maintenant) then floor else null end) as $r
  | (if $r != null and $r <= $maintenant then 0 else .used_percentage | pct end) as $p
  | "\($nom) \($p | barre) \("\($p)%" | teinte($p))"
    + (if $r != null and $r > $maintenant then " → \($r | strflocaltime($format))" else "" end);
# Quotas partagés entre sessions. Chaque processus de Claude Code ne les
# apprend que par les en-têtes de ses propres réponses de l'API : une
# session inactive garde un pourcentage ancien. L'usage peut aussi baisser
# dans une même fenêtre : un reset de limite (Claude Code 2.1.332) rend
# l'usage, et la fenêtre 7j garde son heure de remise à zéro. La lecture la
# plus récente gagne donc, même plus basse. Chaque lecture porte vu (ms) :
#   - l'heure où le lanceur l'a vue changer dans son processus (pid de
#     Claude Code, passé par barre-etat.sh) : une réponse venait d'arriver ;
#   - pour un processus pas encore relevé, son démarrage (maintenant moins
#     cost.total_duration_ms), borne basse : la lecture est d'après ;
#   - 0 si l'âge est inconnu (pas de pid, fichier d'une version précédente,
#     heure à venir : horloge reculée depuis, la lecture passerait devant
#     toutes les suivantes).
# Une fenêtre qui finit plus tard (de plus d'une heure) l'emporte d'abord :
# elle est forcément plus récente. À vu égal, la plus haute, puis l'heure
# de remise à zéro la plus tardive : toutes les sessions retiennent la même
# lecture, au lieu de réécrire chacune la sienne à chaque passage. Seules
# les lectures complètes, en cours et d'heure crédible comptent.
def lecture($maintenant):
  select(type == "object" and (.used_percentage | type) == "number"
         and (.resets_at | credible($maintenant)) and .resets_at > $maintenant)
  | {used_percentage, resets_at,
     vu: (.vu | if type == "number" and . <= ($maintenant + 60) * 1000 then . else 0 end)};
def recente($a; $b):
  if $a == null then $b elif $b == null then $a
  elif $a.resets_at > $b.resets_at + 3600 then $a
  elif $b.resets_at > $a.resets_at + 3600 then $b
  elif [$b.vu, $b.used_percentage, $b.resets_at] > [$a.vu, $a.used_percentage, $a.resets_at] then $b else $a end;
# Relevé d'un processus, gardé dans le partage pour voir ses lectures
# changer d'un passage à l'autre : {pid, five_hour, seven_day}, lectures en
# cours seulement.
def releve($maintenant):
  . as $e | reduce ("five_hour", "seven_day") as $k ({pid: $e.pid};
    (($e[$k] | lecture($maintenant)) // null) as $l | if $l != null then .[$k] = $l else . end);
# Montant en unités mineures (centimes) : 4275 avec 2 décimales donne
# « 42,75 € ». Séparateur décimal à la française ; espace insécable avant le
# symbole, pour que le repli ne les sépare pas. Jamais négatif.
def argent($d; $sym):
  ([round, 0] | max) as $m | (pow(10; $d) | round) as $p
  | "\($m / $p | floor)"
    + (if $d > 0 then "," + ("\($p + $m % $p)" | .[1:]) else "" end)
    + (if $sym != "" then "\u00a0\($sym)" else "" end);
# Relevé de releves.sh (rtk.json, extras.json) : objet daté (vu, secondes)
# de moins de $age secondes ; rien s'il manque, est abîmé ou trop ancien
# (relevé qui échoue depuis : un chiffre trop vieux tromperait).
def releve_frais($maintenant; $age):
  strings | try fromjson catch null | objects
  | select((.vu | type) == "number" and $maintenant - .vu <= $age);
# Cache de prompt. Chaud (vert) : heure d'expiration ; Claude Code relance
# la barre à cette heure-là. Froid (jaune) : la prochaine requête réécrit le
# cache, soit à peu près tout le contexte en tokens. Absent tant qu'aucune
# requête n'a été mise en cache.
def cache($maintenant):
  select(type == "object" and .caching_observed == true)
  | (.expires_at | if type == "number" then floor else null end) as $e
  | if .warm == true and ($e == null or $e > $maintenant) then
      ("cache" | en("32")) + (if $e != null then " → \($e | strflocaltime("%H:%M"))" else "" end)
    else
      ("cache froid" | en("33"))
      + (.recache_tokens_if_cold | if type == "number" and . > 0 then ", \(tk) à réécrire" else "" end)
    end;
# Retour à la ligne. Claude Code coupe au bord du terminal chaque ligne trop
# longue (wrap "truncate") : la barre est donc repliée ici, en lignes d'au
# plus $w colonnes. Largeur comptée en caractères, couleurs retirées : les
# caractères larges (CJK, emoji) compteraient pour 2 à l'écran.
def largeur: gsub("\u001b\\[[0-9;]*m"; "") | length;
# Éléments (tableau de chaînes) rangés en lignes d'au plus $w colonnes,
# séparés par $sep sur une même ligne ; un élément qui ne tient plus passe
# entier à la ligne suivante, un élément plus large qu'une ligne est coupé
# par f (tableau de morceaux). Aucune ligne ne commence par le séparateur.
def lignes($sep; $w; f):
  reduce .[] as $s ({l: [], c: null, n: 0};
    ($s | largeur) as $n
    | if .c != null and .n + ($sep | length) + $n <= $w then .c += $sep + $s | .n += ($sep | length) + $n
      elif $n <= $w then .l += [.c | strings] | .c = $s | .n = $n
      else ($s | f) as $m
        | .l += [.c | strings] + $m[:-1] | .c = $m[-1] | .n = ($m[-1] | largeur)
      end)
  | .l + [.c | strings];
# Mot plus large qu'une ligne (nom de projet très long) : coupé tous les $w
# caractères, jamais au milieu d'une séquence de couleur.
def decoupe($w):
  reduce scan("\u001b\\[[0-9;]*m|[\\s\\S]") as $j ({m: [], c: "", n: 0};
    if $j | test("^\u001b\\[") then .c += $j
    elif .n >= $w then .m += [.c] | .c = $j | .n = 1
    else .c += $j | .n += 1 end)
  | .m + [.c];
# Couleur coupée par un passage à la ligne : refermée en fin de ligne,
# rouverte au début de la suivante.
def recolore:
  reduce .[] as $l ({o: [], sgr: ""};
    (reduce ($l | scan("\u001b\\[[0-9;]*m")) as $e (.sgr; if $e == "\u001b[0m" then "" else . + $e end)) as $s
    | .o += [.sgr + $l + (if $s != "" then "\u001b[0m" else "" end)] | .sgr = $s)
  | .o;
# Segments séparés par « | » ; un segment plus large qu'une ligne est coupé
# aux espaces, ses mots trop longs tous les $w caractères.
def replie($w):
  lignes(" | "; $w; split(" ") | lignes(" "; $w; decoupe($w))) | recolore;

# Chaque segment est suivi de ? : une donnée d'un type inattendu (schéma
# changé par une mise à jour de Claude Code) retire ce segment seulement,
# au lieu d'une erreur de jq qui viderait toute la barre. Modèle et effort,
# repris tels quels, passent par strings : join refuse un objet ou un
# tableau (erreur, barre vide) ; une chaîne vide laisserait un segment vide.
now as $maintenant
| ($maintenant * 1000 | floor) as $ms
| (($ARGS.named.partage | strings | try fromjson catch null | objects) // {}) as $p
| (($ARGS.named.processus | strings | select(. != "")) // null) as $pid
| ((try (.cost.total_duration_ms | numbers | [$ms - floor, 0] | max) catch null) // 0) as $debut
# Quotas affichés : la lecture la plus récente entre ce processus et le
# partage. Une session sans quotas d'abonnement n'en reprend pas : clé
# d'API (pas de rate_limits), ou passerelle Claude (rate_limits réduit à
# spend_limit, schéma de Claude Code 2.1.330). $q : nouvel état du partage,
# lectures retenues et relevés des processus (32 au plus, les derniers
# écrits ; un relevé inchangé garde sa place, sans quoi le fichier serait
# réécrit à chaque passage).
| ((try (.rate_limits | objects | select(has("five_hour") or has("seven_day")) | . as $r
    | ((($p.processus | arrays) // [])
       | map(objects | select(.pid | type == "string") | releve($maintenant) | select(length > 1))) as $releves
    | (if $pid == null then null else $releves | map(select(.pid == $pid)) | .[0] end) as $avant
    | reduce ("five_hour", "seven_day") as $k ({releve: {pid: $pid}, q: {}};
        (($r[$k] | lecture($maintenant)) // null) as $l
        | (if $l == null then null
           elif $pid == null then $l | .vu = 0
           elif $avant == null then $l | .vu = $debut
           elif $avant[$k] == null then $l | .vu = $ms
           elif [$avant[$k].used_percentage, $avant[$k].resets_at] == [$l.used_percentage, $l.resets_at]
             then $l | .vu = $avant[$k].vu
           else $l | .vu = $ms end) as $s
        | (if $s != null then .releve[$k] = $s else . end)
        | recente($s; ($p[$k] | lecture($maintenant)) // null) as $m
        | if $m != null then .q[$k] = $m else . end)
    | (if $pid == null then $releves
       elif (.releve | length) == 1 then $releves | map(select(.pid != $pid))
       elif .releve == $avant then $releves
       else ($releves | map(select(.pid != $pid))) + [.releve] end
       | .[-32:]) as $liste
    | .q + (if $liste == [] then {} else {processus: $liste} end)) catch null) // null) as $q
| [ ((.workspace.project_dir // .workspace.current_dir // .cwd // "") | split("/") | map(select(. != "")) | last // empty)?,
    (.model.display_name | strings | select(. != ""))?,
    # Niveau d'effort seul (high, xhigh…), sans le mot « effort ».
    (.effort.level | strings | select(. != ""))?,
    (if .fast_mode == true then "fast" | en("36") else empty end)?,
    (.context_window | objects | . as $w | .used_percentage
      | if type != "number" then empty else pct as $p
        | ($w.context_window_size | if type == "number" and . > 0 then . else null end) as $s
        # Tokens utilisés : total_input_tokens (fourni par Claude Code 2.1.288),
        # sinon somme de current_usage, sinon déduits du pourcentage.
        | (($w.total_input_tokens | numbers)
            // ($w.current_usage | objects
                 | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0))
            // (if $s != null then $s * $p / 100 else null end)) as $u
        | fenetre($u; $p; $s) as $f
        | ($p | barre)
          + (if $u != null then " \($u | tk)" else "" end)
          + (if $f != null then " / \($f | tk)" else "" end)
          + " " + ("\($p)%" | teinte($p))
      end)?,
    (.prompt_cache | cache($maintenant))?,
    # Sans lecture partageable, celle de la session telle quelle.
    ($q.five_hour // .rate_limits.five_hour | limite("5h"; "%H:%M"; $maintenant))?,
    ($q.seven_day // .rate_limits.seven_day | limite("7j"; "%a %H:%M"; $maintenant))?,
    # Usage supplémentaire (extra usage), relevé de moins de 6 h : part
    # consommée de la limite mensuelle, puis ce qu'il reste. Absent s'il est
    # désactivé. Montants en unités mineures (decimal_places).
    ($ARGS.named.extras | releve_frais($maintenant; 21600) | .extra_usage | objects
      | select(.is_enabled == true and (.monthly_limit | type) == "number" and (.used_credits | type) == "number")
      | (.decimal_places | if type == "number" and . >= 0 and . <= 6 then floor else 2 end) as $d
      | (.currency | if . == "EUR" then "€" elif . == "USD" then "$" elif . == "GBP" then "£"
                     elif type == "string" then . else "" end) as $s
      | ((.utilization | numbers)
          // (if .monthly_limit > 0 then .used_credits * 100 / .monthly_limit else 100 end) | pct) as $p
      | "extra \($p | barre) \("\($p)%" | teinte($p)) reste \(.monthly_limit - .used_credits | argent($d; $s))")?,
    # rtk (tous projets), relevé de moins d'une heure : tokens retirés des
    # sorties de commandes, et leur part de ce que ces commandes auraient
    # produit sans filtre. Absent tant que rtk n'a rien économisé.
    ($ARGS.named.rtk | releve_frais($maintenant; 3600) | .summary | objects
      | select((.total_saved | type) == "number" and .total_saved > 0)
      | "rtk " + ("−\(.total_saved | tk)" | en("32"))
        + (.avg_savings_pct | if type == "number" then " (\(round)%)" else "" end))?
  ]
# Largeur de la barre : COLUMNS, que Claude Code donne à la commande
# (largeur du terminal), moins les 2 colonnes de marge du pied de page de
# chaque côté. Sans COLUMNS lisible (barre lancée seule), une seule ligne.
# Chiffres ASCII seulement, vérifiés sans regex : tonumber accepte des
# espaces ou non selon la version de jq, et le « $ » d'une regex admet un
# saut de ligne final (« 80\n » passait, puis tonumber échouait : barre
# entière vide). try : aucune valeur de COLUMNS ne vide la barre.
| ((try ($ENV.COLUMNS | strings | select(explode | length > 0 and all(.[]; . >= 48 and . <= 57))
         | tonumber | select(. > 0)) catch null) // null) as $colonnes
| if $colonnes == null then join(" | ") else replie([$colonnes - 4, 1] | max) | join("\n") end
# Pour barre-etat.sh, une dernière ligne : les quotas à enregistrer s'ils
# diffèrent du partage, sinon null. Toujours présente, elle se détache
# sans ambiguïté, même d'une barre vide.
| if $ARGS.named | has("partage") then
    "\(.)\n\(if $q != null and $q != $p then $q | tojson else "null" end)"
  else . end
