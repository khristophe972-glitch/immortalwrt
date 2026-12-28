# Network quality — portage LuCI du « Speed & latency » de milkflint

> Chantier du 05/12/2026. Source : `OddBlueDog/openwrt@milkflint-25.12`.
> Page d'origine : `milkflint/ui/src/features/network-quality/` (UI React maison,
> groupe « speed » = « Speed & latency »). Moteur d'origine :
> `milkflint/rust/crates/milkflint-collectors/src/network_quality/` — un démon
> Rust (`milkflintd`) qui **remplace** l'ancienne sonde ucode (`rpcd.uc` +
> `bin/netquality`) et expose `ubus milkflint.netquality status|history`.

## Ce qui est porté

Mêmes mesures, mêmes fenêtres, mêmes réglages, même format de données :

- toutes les `interval` s (2–300, défaut 5) : ping de la **gateway WAN**
  (`/bin/ping -c1 -W1`), ping de la cible **internet** (`ping_target`,
  défaut 1.1.1.1, `-W2`), lookup DNS du domaine `dns_domain` (défaut
  openwrt.org) sur chaque serveur DNS ;
- toutes les 60 s : ping d'un hôte Vultr au **Royaume-Uni, en Europe et aux
  États-Unis** (`routes`, activé par défaut) ;
- échantillons d'une heure (`/tmp/netquality/state.json`, conservés à travers
  un redémarrage de la sonde) ; historique de minutes et de quarts d'heure
  (`/root/netquality/AAAA-MM-JJ[-15m].jsonl`, jours **UTC**, `history_days` 0–31, défaut 7) ;
- score 0–100 : perte 25 %, latence typique 30 %, jitter 15 %, DNS 15 %,
  gateway 15 % (une gateway qui ne répond pas au ping est **exclue** du score).

## Architecture du portage

| Pièce | Emplacement | Rôle |
|---|---|---|
| Sonde | `package/netquality/files/usr/lib/netquality/netquality.uc` | boucle ucode lancée par procd ; écrit l'état et l'historique |
| Service | `package/netquality/files/etc/init.d/netquality` | procd, `respawn` (la sonde relit l'UCI à chaque tour : pas de `file`, un Save & Apply ne la redémarre pas) |
| Activation | `package/netquality/files/etc/uci-defaults/90-netquality` | `enable` au premier boot (la sonde tourne même à `enabled='0'`, où elle ne mesure pas) |
| Réglages | `/etc/config/netquality` | `enabled` (**défaut 1**, comme la source), `interval`, `ping_target`, `dns_domain`, `dns_server`, `routes`, `history_days` |
| API | `package/netquality/files/usr/share/rpcd/ucode/netquality.uc` | plugin rpcd : `netquality status {since}` et `netquality history {span,step}` (même contrat que `milkflint.netquality`) |
| ACL | `package/netquality/files/usr/share/rpcd/acl.d/netquality.json` + ACL de `luci-app-qos-mt6000` | lecture ubus `netquality` |
| Page | `package/luci-app-qos-mt6000/htdocs/luci-static/resources/view/network/netquality.js` | Score + anneau, barres par sonde, graphe 1 h, historique 6 h/24 h/7 j, tables DNS et routes, formulaire |
| Menu | `admin/network/netquality` (ordre 61) dans `luci-app-qos-mt6000` | page « Network quality » |
| Image | `.github/workflows/build.yml` | `CONFIG_PACKAGE_netquality=y` (deux blocs) + preuve kconfig |

Le paquet `luci-app-qos-mt6000` dépend de `+netquality` ; `netquality` dépend de
`+ucode +ucode-mod-fs +ucode-mod-uci +bind-dig +rpcd-mod-ucode`. Aucune dépendance
sur le démon milkflint, aucune modification de `qos-mt6000` ni du datapath.

## Écarts avec la source (déclarés)

- **DNS** : la source introspecte SmartDNS/dnsproxy pour trouver les serveurs que
  les clients utilisent ; ici on lit `/etc/resolv.conf` (SmartDNS primary sur
  `127.0.0.1:53`), ou l'option `dns_server` (`adresse#port`). Le temps DNS est le
  **« Query time » de dig** : c'est le temps du serveur, pas le coût de lancement
  du processus.
- **Gateway** : ping busybox (la source utilise le même `/bin/ping` en repli).
- **`enabled`** : la source continue de sonder même désactivée (le drapeau n'est
  lu que par `status`) ; ici `enabled='0'` **arrête les mesures** (la sonde dort,
  l'état et l'historique restent lisibles).
- L'UI React n'est pas reprise : la page est réécrite en JS LuCI, avec les mêmes
  fenêtres (5 min pour le score et les barres, 1 h pour le graphe) et les mêmes
  formules de score.

## Limites connues

- L'historique vit dans `/root/netquality` : il **ne survit pas à un flash**
  (`/root` n'est pas dans la sauvegarde sysupgrade) ; la sonde le reconstruit.
- Écriture flash : une ligne de minute par minute (et un résumé par quart
  d'heure), prune quotidienne à `history_days`.
- Sans `dig` (paquet `bind-dig`) le DNS est nul ; sans résolveur à
  `127.0.0.1:53` le DNS mesuré est celui de `resolv.conf`.
- Le score est un indicateur, pas une mesure de débit : rien n'est envoyé en
  charge (deux pings et un `dig` par intervalle).

## Test sur le routeur (après flash, avec accord)

```
/etc/init.d/netquality enable
/etc/init.d/netquality start
uci set netquality.netquality.enabled='1'
uci commit netquality
ubus call netquality status '{"since":0}'
ubus call netquality history '{"span":3600,"step":60}'
logread | grep -i netquality
ls -la /tmp/netquality /root/netquality
```

Attendu : `status` renvoie `targets` (gateway, internet, `dns_servers`), des
`samples` qui augmentent toutes les `interval` s ; `history` des buckets ;
`/root/netquality/AAAA-MM-JJ.jsonl` grossit d'une ligne par minute. Page :
**Réseau → Network quality**, score + anneau, courbes gateway/internet/DNS,
tables, formulaire qui enregistre et s'applique.

## Rollback

Retirer `CONFIG_PACKAGE_netquality=y` de `build.yml`, supprimer
`package/netquality/`, la vue et l'entrée de menu de `luci-app-qos-mt6000` ;
rien d'autre ne change (aucune config live, aucun service existant modifié).

## Correctif live du 05/12/2026 — `require ubus` (classe disparue)

La page demandait `'require ubus'` : cette classe LuCI n'existe plus, l'ancien
`ubus.js` a été fondu dans `rpc.js` (vérifié sur le commit installé
`6839c87` : `modules/luci-base/htdocs/luci-static/resources/` ne contient que
`rpc.js`). Résultat côté navigateur : `HTTP error 404 while loading class file
"/luci-static/resources/ubus.js"` — page Network quality morte.

Correctif : `'require rpc'` + deux `rpc.declare` (`rpcStatus`, `rpcHistory`),
appelés directement (le module rpc n'expose pas de `call(object, …)` public).
L'ACL ubus `netquality status|history` reste la même.

- **Repo** : `package/luci-app-qos-mt6000/htdocs/luci-static/resources/view/network/netquality.js`
  (`rpc` à la place de `ubus`), `node --check` OK ; `grep -rn "require ubus"
  /www/luci-static/resources` = 0 sur le routeur après copie.
- **Live (05/12)** : fichier copié à la main sur le routeur, sauvegarde
  `/root/netquality.js.bak-20261205` ; `/www/.../netquality.js` = version `rpc`.
  ⚠️ Cette copie **ne survit pas à un flash** : l'image suivante doit porter le
  correctif commité. Rollback live : recopier
  `/root/netquality.js.bak-20261205` à sa place.
- Symptôme résiduel : Chrome garde l'ancienne vue en cache malgré `Ctrl+Shift+R`
  (URL de vue versionnée par LuCI, pas par le fichier) — vider les données du
  site `192.168.8.1` (ou navigation privée) ; les autres navigateurs chargent
  d'emblée la bonne version.

## Correctifs du 05/12 (après mise en service) — commit `64f73325e8`

Trois défauts réels trouvés en production, puis une contre-expertise à deux axes
(aucun P0) :

- **Sonde : crash au premier round.** ucode n'a **pas de hoisting** : une variable
  libre est résolue à la compilation de la fonction ; `round()` compilé avant le
  `let st` faisait un accès global → `access to undeclared variable st` (exit 254,
  153 respawns). `st` est déclaré en tête, avant les fonctions. `merge()` utilise
  `smp` pour ne plus masquer `st`.
- **Page : `rpc.declare` avec `params` tableau = arguments POSITIONNELS** :
  `rpcStatus(0)`/`rpcHistory(span, step)`. L'appel objet envoyait
  `since = {"since":0}` (signature ubus refusée) et, sans `reject:true`, rpc
  résolvait le **texte** d'erreur comme résultat → « Probe disabled » et zéro
  donnée. `reject:true` ajouté aux deux déclarations.
- **Page : `E(..., {innerHTML: …})` ne pose que l'attribut** (`setAttribute` dans
  `DOM.attr`) : le SVG et l'anneau de score ne s'affichaient pas. Helper
  `htmlNode()` (assignation de la propriété `innerHTML`).
- **Page : deux graphes comme la référence milkflint** — sélecteur unique
  (Last hour / 6 h / 24 h / 7 j) pilotant « Latency » et « Routes » ; l'ancien
  graphe History séparé est supprimé. En live, **seuls les échantillons porteurs
  de `routes`** sont des points : une sonde routes par minute produisait sinon des
  segments d'un seul point, qu'SVG ne trace pas (P1 de la contre-expertise).
- **Sonde : trou de la vue 7 j après redémarrage** (P1 pré-existant) — le
  trimestre en cours n'existait qu'en mémoire ; le résumé `-15m` écrit à la
  frontière ne couvrait que le temps depuis le redémarrage, et le plugin le
  croyait couvrant. La sonde **reconstruit le trimestre courant depuis le
  fichier de minutes du jour** au démarrage (couvre respawn **et** reboot).
- Divers : gateway hors du graphe sauf `gateway_answers === true`, historique
  conservé si un chargement échoue, réponse d'une période abandonnée ignorée
  (jeton), dates dans l'axe des longues périodes, texte de l'anneau lisible en
  thème sombre, placeholder traduit.

P2 restants (non bloquants, consignés) : `gateway_answers` collant (ne repasse
à false qu'au changement de passerelle), `dns_targets` IPv4 seulement,
`gateway()` sans métrique, échecs d'écriture silencieux, clés DNS passées par
`innerHTML` (donnée root, pas distante), unités non traduites.

## État live du 05/12

Sonde et vue redéployées à la main sur le routeur (dépannage), sauvegardes
`/root/netquality.uc.bak-20261205` et `/root/netquality.js.bak-20261205`
(versions d'image d'origine). ⚠️ Ces copies **ne survivent pas à un flash** :
l'image doit porter `2ce1320e06` (rpc) puis `64f73325e8` (sonde + graphes).

### Mesure DNS à froid — option `dns_cold` (06/12)

Le cache SmartDNS (100 entrées + prefetch) rendait la mesure DNS **0 ms** : le `dig` était
servi par le cache. `dns_cold='1'` (défaut, 06/12) fait interroger à chaque tour un **libellé
jamais vu** (`cold<hex>.<dns_domain>`, ex. `cold6b151de00.openwrt.org`) : aucun cache ne peut
répondre, le « Query time » de `dig` est le **vrai aller-retour du résolveur** (SmartDNS → DoT).
`dns_cold='0'` mesure `dns_domain` lui-même (retour à 0 ms si en cache). Mesuré live (06/12) :
**10-30 ms** à froid contre 0 ms à chaud ; le premier tour d'un nom froid peut coûter ~80 ms
(résolution récursive complète). Coût : un NXDOMAIN toutes les 5 s et par serveur DNS sondé.

**Domaine de mesure : `free.fr` depuis le 06/12** (UCI, aucun rebuild ; choix de Christophe).
Comparatif à froid par SmartDNS (3 mesures) : `openwrt.org` 10-20 ms, `example.com` 10/10/10,
`ovh.com` 10/10/10, **`free.fr` 10/0/10** — ses 0 viennent du **cache négatif de zone** de
SmartDNS (SOA de `free.fr` en cache ⇒ NXDOMAIN rendu localement, pas d'aller-retour) : le graphe
alterne donc 0 et 10 ms. Accepté tel quel. `cloudflare.com`/`google.com` : mêmes 0 locaux.
La latence mesurée ≠ le ping des résolveurs : c'est la récursion complète.

### Cibles de route configurables par l'UCI (paquet, 05/12)

La liste `ROUTES` n'était plus qu'un **défaut** : `settings()` appelle `routes_from(s)`,
qui lit **`list route`** dans `/etc/config/netquality`. Deux formes :
`list route 'Paris=par-fr-ping.vultr.com'` (clé = slug du libellé, ici `paris`) ou
`list route 'eu=Paris=par-fr-ping.vultr.com'` (clé = `eu`, continuité de l'historique).
La clé nomme la série dans l'historique et l'état : la changer repart de zéro.
Liste vide, entrées invalides (clé/libellé commençant par `-`, hôte hors
`HOST_RE`), clés dupliquées ignorées ; si **aucune** entrée ne survit ⇒ repli sur
les trois défauts Vultr. ⚠️ Une liste **valide remplace les défauts en entier** :
une seule entrée ne laisse qu'une cible (constaté au flash du 05/12 — Paris seul,
UK/US disparus ; corrigé en ajoutant `uk=…` et `us=…` à la liste). Testé avec le vrai code (`ucode -c` + extraction des
fonctions) : défauts 3, `Paris=…` → clé `paris`, `eu=Paris=…` → clé `eu`,
`-bad=…` → repli. Une fois cette image flashée, changer une cible = `uci
add_list`/`del_list` + restart, **plus aucun commit** (l'option vit dans `/etc`,
préservée par sysupgrade). La page LuCI pose ses options une à une
(`uci.set`) : elle ne touche pas `route`.

### Cible de route « Europe » remplacée par Paris (05/12, live seulement)

Le nœud `fra-de-ping.vultr.com` (Francfort) est joint via **Amsterdam + PCCW** et
mesurait ~17 ms, plus que Londres (~11 ms) : chemin de peering, pas distance. Sur
demande, la ligne 38 de `/usr/lib/netquality/netquality.uc` est passée à
`{ key: 'eu', label: 'Paris', host: 'par-fr-ping.vultr.com' }` (`108.61.209.127`,
mesuré **~3-6 ms**). Même `key` `eu` ⇒ continuité des séries (l'historique antérieur
porte les valeurs Francfort). Sauvegarde :
`/root/netquality.uc.bak-20261205-paris`. ⚠️ **Perdu au prochain flash** tant que
l'image ne porte pas le paquet corrigé ci-dessus ; la config live contient déjà
`list route 'eu=Paris=par-fr-ping.vultr.com'`, donc l'image suivante reprend Paris
sans intervention.
