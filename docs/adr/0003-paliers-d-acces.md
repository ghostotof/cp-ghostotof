# ADR 0003 — Trois paliers d'accès : anonyme, invité, approuvé

> **Vocabulaire (2026-10-14, #602).** Les termes canoniques du domaine sont dans [`CONTEXT.md`](../../CONTEXT.md) ; ce document, antérieur au
> glossaire, en emploie d'autres. Le titre « anonyme, invité, approuvé » désigne le **palier anonyme**,
> le **palier de base** et le **palier de confiance**. « Palier intermédiaire » est le **palier de base** ;
> « palier nominatif » et « palier supérieur » sont le **palier de confiance** — « nominatif » ne qualifie
> plus qu'une donnée ou un compte. « Invité » y a trois sens : le « compte invité (générique) » est
> l'ancien compte partagé, retiré ; le « jeton invité », comme le « compte invité réel » écarté en D6,
> est l'**accès de base** ; « invité → `ROLE_TRUSTED` gardé » (D1) parle d'un **compte** créé par
> **invitation**. Le « parcours anonymisé » abandonné en D5 portait sur la **chronologie professionnelle**,
> nominative par nature.

- Statut : **accepté, mis en œuvre** (2026-09-12, clos le 2026-09-15) — socle D1/D2/D4/D7 mergé
  (PR #41), D6 (PR #46-48), D5 1/3 études de cas (PR #49-53) et D5 2/3 CV sans identité (PR #69, #71)
  mergés les 2026-09-12/13. **D5 3/3 (parcours anonymisé) est abandonné, décision du 2026-09-13** —
  voir D5. En production depuis `v0.9.0` (2026-09-13). Voir « Clôture » en fin de document pour ce
  qui a suivi la release et ce qui reste éditorial. **Amendée le 2026-09-21** (3e audit, constat
  A9) : le risque accepté « le logout ne révoque pas le jeton » est consigné en fin de
  « Conséquences » — **réduit le 2026-10-28** (#650) : un jeton antérieur au dernier changement de
  mot de passe du compte est refusé par toute route de l'API qui exige un rôle ; **amendée le 2026-10-29**
(#748, F1, puis R35) : `BEARER` et `XSRF-TOKEN` sont des cookies de session, tout cookie refusé est effacé par le premier
401 d'une route protégée, et une route publique sert l'anonyme sans y toucher ; **amendée le 2026-11-29** (#732) :
un JWT ne sert que le compte qui l'a obtenu. **D1 amendée le 2026-10-19** (ADR 0006, issue #379) : le serveur MCP sert le
  palier de base sans authentification, voir l'encadré sous D1.
- Date : 2026-09-10
- Portée : `config/packages/security.yaml`, `src/Security/User`, `src/Security/Authentication`,
  `tests/Security/ApiRouteExposureTest.php`, frontend `presentation/pages/LoginPage.vue` + garde de
  routeur, objectif n°9 du projet, ADR 0001 (section « Risque opérationnel du compte invité générique »)

## Contexte

L'objectif n°9 impose que rien d'identifiant ne soit exposé avant authentification. Aujourd'hui, un
seul rôle porte cette frontière : `ROLE_USER` ouvre `GET /api/cv` et `GET /api/me`, donc l'identité
réelle, les employeurs et le parcours.

L'ADR 0001 a documenté le prix de ce choix : **il n'existe aucun palier entre « visiteur anonyme » et
« accès complet aux données personnelles »**. La fuite des identifiants du compte invité générique
équivaut donc à publier le CV. Sa note finale envisageait déjà la sortie, en recommandant « un rôle
dédié (ex. `ROLE_GUEST`) donnant moins que `ROLE_USER` ». La présente décision retient l'inverse, et
la section « Alternatives écartées » dit pourquoi.

Deux constats ont motivé la reprise du sujet.

**Le compte invité générique n'a jamais été créé, et la page « À propos » le promet en production.**
Sa carte « Confidentialité » affirme qu'un compte invité permet de découvrir le site. Rien ne permet
aujourd'hui de s'en servir : aucun identifiant n'est affiché, et la page de connexion n'en dit rien.
Le site annonce une possibilité qui n'existe pas.

**Le palier unique est trop coûteux pour le visiteur légitime.** Obtenir l'accès suppose un échange
avec l'auteur du site. Un lecteur professionnel intéressé mais pressé renonce avant, et repart avec
la seule partie publique, qui ne parle jamais de travail réel.

## Décisions

### D1 — Trois paliers, et ce qui distingue le deuxième

| Palier | Nature réelle | Obtention |
|---|---|---|
| Anonyme | Publiable **et** indexable | Aucune action |
| `ROLE_USER` | Publiable, **non indexable** | Un clic, sans identifiants |
| `ROLE_TRUSTED` | Identifiant, **jamais publiable** | Accordé nominativement par `ROLE_SUPER` |
| `ROLE_SUPER` | Administration | Inchangé, amorçage CLI |

*Précision du 2026-09-13 (Task 12, #56) :* « accordé nominativement » se lit au pied de la lettre —
`ROLE_TRUSTED` ne s'attribue **que** par l'invitation, qui lie l'octroi à une adresse e-mail, donc à
une personne. La CLI (`app:user:create`) ne le propose pas et ne le proposera pas : un compte CLI
n'a qu'un `username`, il ne dirait pas à qui le CV a été ouvert. Elle reste limitée à `ROLE_SUPER`,
pour le premier administrateur ; que celui-ci hérite de `ROLE_TRUSTED` est assumé, l'administrateur
du site étant par construction la personne identifiée. Un test pince ce refus.

*Précision du 2026-09-13 (revue de sécurité, #78 pt 3) :* la même lecture vaut pour la rétrogradation
`ROLE_SUPER` → `ROLE_TRUSTED` depuis le backoffice. `CpgUserRoleAdministrator` ne conserve
`ROLE_TRUSTED` que si le compte a un e-mail ; un compte CLI promu puis rétrogradé retombe au palier de
base, sinon promotion + rétrogradation serait une voie détournée vers exactement ce que la CLI refuse.
Deux tests pincent les deux cas (invité → `ROLE_TRUSTED` gardé, CLI → `/api/cv` 403).

Le palier intermédiaire **n'est pas un contrôle d'accès et ne doit jamais être présenté comme tel.**
Un script obtient le jeton aussi facilement qu'un humain, en une requête. Ce qui est placé derrière
est donc, de fait, public.

Ce qu'il apporte réellement est autre chose, et cela mérite d'être nommé parce que c'est un objectif
atteignable là où la confidentialité ne l'est pas : ce qui exige une requête authentifiée n'est pas
indexé par un moteur, pas archivé, pas collecté par les aspirateurs ordinaires. C'est de la
**discrétion**, pas du secret. Ne pas remonter dans une recherche sur son nom est possible ;
empêcher un lecteur déterminé de lire ne l'est pas.

Conséquence directe et structurante : **la règle d'admission au palier intermédiaire est « accepterais-je
de publier ceci ? »**. Si la réponse est non, le contenu appartient au palier supérieur.

**Amendement du 2026-10-19 (ADR 0006, issue #379) — « non indexable » ne veut plus dire « exige une
authentification ».** Le serveur MCP sert les contenus du palier de base **sans jeton**. Ce que la
discrétion protège tient toujours : un moteur n'indexe pas les réponses à des POST JSON-RPC, et le
GET du transport MCP n'ouvre qu'un flux d'événements. Ce qui change est le prix de la lecture : un
appel de protocole au lieu d'une requête authentifiée — et l'un comme l'autre s'obtiennent en une
requête, ce que le paragraphe précédent assumait déjà. La colonne « Nature réelle » se lit donc :
publiable, **non servi à un robot d'indexation**. La règle d'admission ne change pas, et rien de
nominatif ne descend : le palier de confiance passe, côté MCP, par une connexion MCP (ADR 0006 D3).

### D2 — `ROLE_USER` change de sens, et c'est le cœur de la décision

`ROLE_USER` devient le palier le plus bas, celui de quiconque a cliqué. Le droit qu'il portait
jusqu'ici passe à `ROLE_TRUSTED`.

Le motif est un détail du code qui décide de tout. `CpgUser::getRoles()` ajoute `ROLE_USER` à **tout**
compte, sans condition. Introduire un rôle *en dessous* aurait donc obligé le jeton invité à ne pas
passer par cette entité, donc à ouvrir **un second chemin d'authentification** à côté de l'existant.
Deux chemins, c'est deux fois la surface d'autorisation, et celui qu'on écrit en second reçoit
toujours moins d'attention que celui qu'on relit chaque jour.

L'inversion garde **un seul chemin** et rend cette ligne exacte au lieu d'en faire un piège : tout
compte authentifié a bien le palier de base, ce qu'elle affirme déjà. Elle remet aussi le nommage en
accord avec Symfony, où `ROLE_USER` signifie « authentifié, sans plus » — sens que le projet
détournait discrètement.

### D3 — Le nom : `ROLE_TRUSTED`

Critère retenu : **un rôle nomme ce qu'il autorise, ou la relation qui fonde l'octroi ; jamais la
façon dont on l'obtient, ni qui est la personne.** Le comment et le qui changent avec le temps, le
droit reste.

`ROLE_TRUSTED` nomme la relation, qui est exactement ce qui fonde l'octroi ici : une décision
nominative après un échange. Il se lit correctement dans une règle d'accès, et ne se périmera pas si
le contenu réservé s'élargit un jour au-delà de l'identité, vers des dépôts privés ou des références.

### D4 — Le CV ne descend jamais au palier intermédiaire

Non négociable, et c'est la contrainte qui borne tout le reste. `GET /api/cv` et `GET /api/me` exigent
`ROLE_TRUSTED`. Y placer le CV reviendrait à publier son identité en croyant l'avoir protégée, ce qui
est pire que de la publier franchement : la fausse protection empêche d'y repenser.

### D5 — Le palier intermédiaire justifie du contenu à créer, pas du contenu déplacé

Il serait vide si l'on se contentait de redistribuer l'existant. Par ordre de valeur :

1. **Études de cas techniques** — un problème, ses contraintes, la solution retenue, ses compromis, un
   résultat mesuré. C'est le contenu qui convainc un lecteur technique, et il n'est pas identifiant
   tant que le client n'est pas nommé. La page « Incidents » prouve que le format est déjà maîtrisé.
2. **CV sans identité** — compétences, années par technologie, réalisations ; ni nom, ni employeurs,
   ni coordonnées. De quoi décider si l'on veut demander le vrai.
3. **Parcours anonymisé** — durées, tailles d'équipe, secteurs, technologies par période. **Le plus
   délicat du lot** : un parcours suffisamment détaillé se ré-identifie par recoupement, surtout sur
   un marché étroit. Rester large sur les dates et les secteurs, ou s'en abstenir.

   **Amendement du 2026-09-13 : on s'en abstient.** Une fois les deux premiers contenus en place,
   ce que ce troisième ajouterait se réduit à une seule chose, la *séquence* dans le temps — et
   c'est précisément la séquence qui sert d'empreinte : une suite « n ans dans tel secteur, puis
   m ans avec telle stack » se recoupe avec un profil public en quelques minutes, même sans nom ni
   date, et le rendre assez large pour ne plus l'être le vide de son intérêt. Le classement des
   technologies par années cumulées est déjà public ; l'ancienneté par domaine et les réalisations
   sont au palier de base. La chronologie est exactement ce que le palier nominatif apporte en
   plus, et c'est là qu'elle reste. **D5 se compose donc de deux contenus, pas trois.**

### D6 — Mécanique du palier intermédiaire

Un endpoint public émet un jeton portant **exactement** `ROLE_USER`, sans passer par un compte en
base. Trois contraintes, chacune pour une raison distincte :

- **Limité en débit par adresse**, sinon c'est un distributeur de jetons. Le projet a déjà deux
  limiteurs de ce type, pour le contact et la définition de mot de passe.
- **Jeton court, sans renouvellement.** Il ne protège rien, mais un jeton de longue durée circule et
  se retrouve collé dans des endroits imprévus.
- **Jamais de compte matérialisé en base.** Un compte invité réel hériterait de `ROLE_USER` par
  `getRoles()`, ce qui est désormais correct, mais il ajouterait un secret partagé à gérer sans rien
  apporter.

**Amendement du 2026-09-13 (issue #76).** Un endpoint anonyme qui *pose* un cookie de session est
exposé au *login-CSRF* : un formulaire HTML sur un site tiers peut le faire soumettre par le
navigateur d'un visiteur du palier de confiance, et la réponse — reçue en navigation de premier
niveau — remplace son jeton par un jeton invité. Rien ne fuit, mais la session est cassée à
distance. La route exige donc l'en-tête `X-Requested-With`, qu'un formulaire ne peut pas poser et
qu'un `fetch()` cross-site ne peut envoyer sans échouer son preflight CORS (`LoginCsrfRequestListener`).
La même garde s'applique à `/api/login_check`, qui avait le même défaut depuis toujours. Écarté :
« refuser si un `BEARER` valide est déjà présent » — dans le scénario cross-site, ce cookie n'est
justement pas envoyé, le serveur ne peut pas savoir que la victime est connectée.

### D7 — Une hiérarchie de rôles est déclarée

Il n'en existe aucune aujourd'hui, et cela ne fonctionne que parce que le rôle de base est ajouté à
tout le monde. Dès qu'un palier intermédiaire apparaît, l'implication doit être écrite :

```yaml
role_hierarchy:
    ROLE_TRUSTED: [ROLE_USER]
    ROLE_SUPER: [ROLE_TRUSTED]
```

Sans elle, un compte d'administration se voit refuser le CV, ce qui est absurde et ne se découvre
qu'à l'usage.

### Ce qui n'est jamais négociable

- **Le palier intermédiaire n'est pas une protection.** Aucune donnée identifiante derrière, jamais,
  quel que soit l'argument d'ergonomie.
- **Le test d'exposition des routes s'écrit avant la bascule**, pas après. Voir les conséquences.
- **La migration des comptes existants se fait par une migration Doctrine**, jamais à la main.

## Conséquences

- **Deux lignes de `access_control` changent de sens sans changer de texte.** C'est le seul vrai
  danger de cette décision, et il est silencieux : le CV passerait de « réservé » à « accessible en un
  clic » sans qu'aucun test ne rougisse ni qu'aucun diff ne le montre. Même famille que la ConfigMap
  nginx qui n'atteignait pas son conteneur et que l'image périmée servie sous le bon nom. L'ampleur
  reste faible : hors tests, `ROLE_USER` n'apparaît que **cinq fois**, dont deux dans les règles
  d'accès et une dans `getRoles()`.
- **`ApiRouteExposureTest` gagne un troisième profil.** Il vérifie aujourd'hui l'anonyme et le compte
  sans droits d'administration ; il devra prouver qu'un compte du palier de base se voit refuser
  `/api/cv` et `/api/me`. **Écrit d'abord**, il échoue, et c'est lui qui garantit ensuite que la
  bascule a bien eu lieu.
- **Une migration Doctrine attribue `ROLE_TRUSTED` à tous les comptes existants**, faute de quoi ils
  perdent l'accès au CV en silence.
- **L'objectif n°9 est reformulé.** Sa rédaction actuelle fait de `ROLE_USER` le seuil de l'accès aux
  données personnelles ; ce seuil devient `ROLE_TRUSTED`. La phrase « il n'y a pas de palier entre
  anonyme et accès complet » cesse d'être vraie.
- **L'ADR 0001 est amendée**, section « Risque opérationnel du compte invité générique » : le compte
  partagé qu'elle décrit n'a plus de raison d'exister, et l'hygiène opérationnelle qu'elle imposait
  disparaît avec lui. C'est le principal gain de sécurité de cette décision : **un secret partagé qui
  ne protégeait rien restait un passif** — à stocker, tourner, retirer d'un dépôt s'il y tombait, et
  réutilisé ailleurs tôt ou tard.
- **La carte « Confidentialité » de la page « À propos » doit être réécrite.** Elle promet un compte
  invité qui n'existera pas.
- **Le frontend gagne un état d'authentification intermédiaire.** La garde de routeur et l'en-tête
  distinguent déjà connecté et non connecté ; il faudra trois cas au lieu de deux.
- **Coût assumé : le contenu du palier intermédiaire n'existe pas encore.** Livrer le mécanisme sans
  le contenu produirait un bouton qui ne donne rien, ce qui est pire que l'absence de bouton.

### Risque accepté — le logout ne révoque pas le jeton (amendement du 2026-09-21, 3e audit, constat A9)

Les faits, relevés dans le code. Le jeton de connexion nominative est un JWT RS256 de
**3600 secondes** (`token_ttl` dans `config/packages/lexik_jwt_authentication.yaml` ; le cookie
qui le porte est de session depuis le 2026-10-29, `set_cookies.BEARER.lifetime: 0`, voir l'amendement
plus bas) ; le jeton du palier de base en vaut **900**
(`BaseAccessController::TOKEN_TTL_SECONDS`, D6). `POST /api/logout` est intercepté par le firewall
`api`, qui est `stateless` : `CookieLogoutListener` construit un 204 et **expire les deux cookies
`BEARER` et `XSRF-TOKEN` dans le navigateur**, via les attributs exacts de la pose
(`AuthCookieFactory::expired()`, issue #87). Il n'écrit **aucun état côté serveur** : aucune liste
de révocation n'est consultée à l'authentification, et le payload ne porte pas de `jti`.

Conséquence, et c'est le risque : **un jeton copié avant la déconnexion reste valable jusqu'à son
échéance**, au plus une heure pour un compte nominatif, quinze minutes pour le palier de base. Se
déconnecter ferme la session du navigateur, pas celle d'un porteur qui détiendrait déjà la valeur.

Pourquoi c'est accepté ici. Le `BEARER` est `HttpOnly` — hors de portée d'un script, donc d'un XSS
—, `Secure` en production et `SameSite=Lax` ; l'extraction par l'en-tête `Authorization` est
désactivée, le cookie est le seul transport. Pour le copier, il faut déjà tenir la machine ou le
navigateur, et dans ce cas la révocation du jeton n'est plus la première des questions. La fenêtre
est courte et sans renouvellement. En face, une liste de révocation réintroduirait exactement ce que
ces deux firewalls évitent : un état serveur **consulté à chaque requête** — donc une lecture de
base ou de cache sur le chemin de toutes les routes authentifiées, à rebours du sans-état, et, s'il
fallait le stocker ailleurs que dans la base, à rebours de l'ADR 0005. Pour un site qui compte
quelques comptes nominatifs, le coût permanent dépasse le gain.

Ce qui rouvre la décision : un rôle donnant accès à des données plus sensibles que le CV ; un
allongement du `token_ttl` ; un vol de jeton constaté ou seulement soupçonné ; ou un nombre de
comptes qui cesse d'être anecdotique. Les deux remèdes, avec leur prix :

- **liste de `jti` révoqués en base** — le payload doit d'abord porter un `jti`, qu'il n'a pas
  aujourd'hui ; coût permanent d'une lecture par requête authentifiée, plus une purge des entrées
  expirées (le CronJob de maintenance en fait déjà une pour `cache_items`). C'est la révocation
  ciblée, la seule qui n'affecte qu'un jeton ;
- **rotation de la clé de signature RS256** (`lexik:jwt:generate-keypair --overwrite`, puis
  remplacement du Secret `jwt-keys` et redéploiement) — coupe-circuit global, immédiat, sans aucun
  état ajouté, mais il invalide **tous** les jetons en cours, y compris ceux du palier de base. À
  réserver à l'incident ; c'est la réponse à « un jeton a fuité et on ne sait pas lequel ».

**Amendement du 2026-10-28 (#650, R1b de la relecture de « Mes connexions MCP », précisé par S1 de la seconde
relecture) — le risque est réduit : un jeton ouvert avant le dernier changement de mot de passe du compte est
refusé, jugé sur la version des identifiants qu'il porte.** Le JWT reste non
révocable *individuellement* — `POST /api/logout` n'écrit toujours aucun état, un jeton copié avant la
déconnexion reste valable jusqu'à son échéance, et la clé de signature reste le coupe-circuit global —,
mais il ne survit plus au mot de passe qu'il a prouvé. C'est la remédiation d'un cookie volé : la personne
(ou un `ROLE_SUPER`, `PUT /api/backoffice/users/{id}/password`, ou le lien d'invitation qui remplace ou pose
un mot de passe) change le mot de passe, et **toute requête suivante portant un cookie ouvert avant le
changement reçoit un 401** — sur toute route de l'API authentifiée par le cookie qui exige un rôle, pas seulement au
consentement MCP où la règle est née (R1) ; une route publique sert la session close comme l'anonyme et l'audite
(amendement du 2026-10-29, R35). Le premier 401 efface les deux cookies d'authentification, comme la déconnexion :
un cookie mort resterait dans le navigateur (l'amendement du 2026-10-29 étend cet effacement à tout cookie refusé par
une route protégée).

**Le mécanisme : une version des identifiants, pas une date** (S1 de la seconde relecture, décision de
l'auteur du 2026-10-28). La première forme (R1/R1b) comparait l'`iat` du JWT à
`cpg_user.credentials_changed_at` (colonne ajoutée puis retirée, `Version20261028200000`, dans le même déploiement : elle n'a jamais été livrée). Elle avait deux défauts : une connexion qui a lu l'**ancien** hachage
(sans verrou, `UserCheckerListener`), vérifié le bcrypt (~270 ms) puis signé son JWT une seconde après la date
du changement — lue avant son COMMIT, tronquée à la seconde — passait, et obtenait même une connexion MCP de
trente jours ; et un décalage d'horloge entre pods refusait à tort une reconnexion légitime. Désormais :

- **`cpg_user.credentials_version`** (`INT NOT NULL DEFAULT 0`) est avancée d'un cran par
  `CpgUser::replacePassword()` — les deux écrivains d'un changement, `CpgUserAdministrator::changePassword()` et
  `PasswordSetupService::activate()`, dans la fermeture du verrou du compte (l'incrément en mémoire est sûr
  sur l'instance relue `FOR UPDATE`) —, **jamais** par `upgradePassword()` (le re-hachage garde le même
  secret) ni à la création du compte ;
- **le JWT en porte une copie, posée à sa création** (revendication `cv`, écouteur Lexik `JWT_CREATED`
  `CredentialsVersionClaimListener`) depuis le `CpgUser` dont le hachage vient d'être vérifié — jamais relue en
  base : c'est ce qui ferme la course, la connexion qui a lu l'ancien hachage porte l'ancienne version quel que
  soit l'instant où son jeton est signé. L'accès de base émet un jeton sans compte, donc sans revendication ;
- **chaque requête compare par égalité** la revendication à la version du compte rechargé
  (`CpgUser::claimsAStaleCredentialsVersion()`), sur le firewall `api` seul
  (`SessionBeforePasswordChangeRefusalListener`) et, en défense en profondeur, au consentement MCP. Une
  revendication **absente vaut 0** : un jeton émis avant le déploiement reste servi tant que le mot de passe n'a
  pas changé (sinon chaque session ouverte au déploiement sauterait) et est refusé dès qu'il a changé. Une
  revendication présente qui n'est pas un entier est refusée.

Pourquoi cela ne rouvre pas le refus d'une liste de révocation (« un état serveur consulté à chaque
requête »). Rien n'est ajouté à lire : le compte est déjà rechargé en base à chaque requête authentifiée
(`cpg_users`), la colonne est sur cette ligne, et la revendication est dans le payload que Lexik vient de
décoder. La comparaison se fait sur le passeport, sans requête SQL ni seconde vérification de signature, et
jamais pour un compte dont le mot de passe n'a pas changé. Écartés : un `jti` révoqué en base (la lecture par
requête que l'ADR refuse), un authentificateur Lexik décoré (recopier une classe du vendor),
`JWTAuthenticatedEvent` (émis après la création du jeton, pour l'enrichir), un `UserChecker` (il ne reçoit
jamais le payload) et, pour la décision elle-même, la comparaison de dates (les deux défauts ci-dessus).

Ce que cela ne ferme pas, et qui reste accepté : la **déconnexion** (elle ne change aucun mot de passe) ;
un cookie volé d'un compte dont personne ne change le mot de passe. La limite de « la même seconde », refusée
dans les deux sens par la forme à date, a **disparu** : se reconnecter aussitôt après un changement est servi.
Ne sont pas concernés l'accès de base (un `BaseAccessUser` reconstruit du payload, sans compte donc sans mot
de passe) ni le jeton d'une connexion MCP (opaque, relu en base, déjà révoqué par le changement de mot de
passe). Aucun JWT n'est rafraîchi par le site : un rafraîchissement ajouté un jour devra reporter la
revendication `cv` d'origine (celle du jeton rafraîchi, jamais une relecture de la version courante, qui
absoudrait un jeton volé) et l'instant d'authentification d'origine dans une revendication à lui. Les
conditions qui rouvrent la décision (ci-dessus) sont inchangées.

**Amendement du 2026-10-29 (#748, F1, décision de l'auteur) — `BEARER` et `XSRF-TOKEN` sont des cookies de
session, et tout cookie refusé est effacé par son premier 401.** Les faits : `set_cookies.BEARER.lifetime` vaut
désormais `0` (Lexik n'écrit alors ni `Expires` ni `Max-Age`) et `AuthCookieFactory::bearer()` et `xsrf()` n'acceptent
plus d'échéance, au login comme à l'accès de base ; le JWT garde son `exp` — `token_ttl` (3600) ou les 900 secondes de
l'accès de base, inchangés. Ce que cela change : le risque « navigateur fermé » — un cookie qui survit à la
fermeture du navigateur, donc une session lisible **et inscriptible** par la personne suivante sur la machine —
**disparaît, sauf navigateur qui restaure la session** (Chrome « Continuer là où vous en étiez », Firefox
« Restaurer la session »), où les cookies de session reviennent avec la session : limite acceptée, le jeton ne vit de
toute façon pas au-delà de son `exp`. Un `XSRF-TOKEN` de session et un `BEARER` de session meurent ensemble : la
boucle « session finie » que produisait un `XSRF-TOKEN` jeté pendant que le `BEARER` survivait (#748, CR3) n'a plus
lieu d'être.

La contrepartie est écrite dans le code : le cookie n'expire plus avec le JWT, et Lexik authentifie dès qu'un `BEARER`
est présent, quelle que soit la route (`JWTAuthenticator::supports()`). Un cookie refusé — JWT expiré, JWT invalide,
session antérieure au changement de mot de passe (amendement précédent) — resterait jusqu'à la fermeture du navigateur.
**Sur une route qui exige un rôle, son premier 401 efface donc les deux cookies** (`StaleSessionCookiesClearingListener`,
`JWT_EXPIRED` et `JWT_INVALID`, par les attributs exacts de la pose) : la requête suivante est anonyme et servie.
**Sur une route publique, rien de tel : elle sert l'anonyme et ne touche pas au cookie** (décision de l'auteur du
2026-10-29, R35, qui remplace `credentials: 'omit'` (R23) et le rejeu d'« Accès instantané » (R24)) :
`PublicRouteIgnoresRefusedSessionListener`, un écouteur de `LoginFailureEvent` sur le seul dispatcher du firewall `api`,
remplace la réponse 401 de Lexik par `null` quand l'`AccessMap` — la source de vérité que lit l'`AccessListener`, sans
seconde liste de ce qui est public — ne demande rien pour la requête. Une route protégée garde son 401 et l'effacement ;
l'invariant n° 8 de `ApiRouteExposureTest` pince, sur chaque route et chaque méthode, qu'un `BEARER` refusé ne donne
jamais un autre statut que l'anonyme. Une session antérieure au changement de mot de passe présentée à une route
publique est servie comme l'anonyme — rien de plus ne lui est donné — et reste auditée à chaque requête. **Limite
acceptée** : l'échéance d'un JWT de **login** n'est pas exposée au frontend, donc la première requête authentifiée qui suit
son expiration prend le 401 (une lecture : 401 ; une écriture : 401, puis, cookies effacés, le 403 sans jeton du CSRF) et
le frontend le lit comme une session finie ; le SPA lit `GET /api/me` à chaque chargement, ce qui fait tomber un cookie mort
dès le premier. L'accès de base expire côté frontend sur l'horloge du poste, un effet d'affichage sans appel réseau.
**Deuxième limite acceptée (CR3-2)** : l'effacement vise un nom de cookie, pas la valeur envoyée ; le serveur ne sait pas
qu'un cookie plus neuf a été posé après l'envoi de la requête, et un `Set-Cookie` n'est jamais conditionnel : la réponse 401
tardive d'une requête authentifiée encore en vol avec un cookie mort efface alors les cookies neufs (fenêtre d'un
aller-retour ; la suite se répare d'elle-même par la reconnexion) — plus étroite depuis R35, puisqu'une lecture publique
n'efface plus rien. **Tolérance d'horloge** : `clock_skew` vaut 5
secondes (`iat` et `exp`), pour qu'un écart d'horloge entre deux pods ne devienne pas un 401 qui efface la session. Ce
que cela ne change pas : un jeton copié reste valable jusqu'à son `exp`
(`POST /api/logout` n'écrit toujours aucun état), la clé de signature reste le coupe-circuit global, et les
conditions qui rouvrent la décision (ci-dessus) sont inchangées. Une session ouverte avant le déploiement garde ses
cookies persistants, une heure au plus.

**Amendement du 2026-11-29 (#732) — un JWT de session ne sert que le compte qui l'a obtenu.** Le fait : le
fournisseur d'utilisateurs du firewall `api` recharge le compte **par nom d'utilisateur** (`user_id_claim` n'est pas
réglé dans `lexik_jwt_authentication.yaml`, le JWT porte `username`). Le JWT d'un compte supprimé — par un `ROLE_SUPER`,
ou par la purge d'une invitation en attente — servait donc, pendant le reste de son `token_ttl` (3600 secondes), le
compte recréé sous le même nom (`app:user:create`, ou la réinvitation de la même adresse, dont le nom est dérivé),
avec les rôles du nouveau compte : les deux versions des identifiants valent 0, la revendication `cv` (amendement du
2026-10-28) ne les distingue pas. Désormais :

- **le JWT porte l'identifiant de son compte**, sous la revendication `aid` (l'UUID, forme RFC 4122), posée à sa
  création par `CredentialsVersionClaimListener` depuis le `CpgUser` dont le mot de passe vient d'être vérifié, jamais
  relue en base. Pas `sub` : un lecteur la prendrait pour l'identifiant par lequel le fournisseur charge le compte, qui
  reste le nom d'utilisateur. L'accès de base émet un jeton sans compte, donc sans revendication ;
- **chaque requête compare** cette revendication à l'identifiant du compte rechargé
  (`CpgUser::claimsAnotherAccount()`), sur le firewall `api` seul (`SessionOfAnotherAccountRefusalListener`, priorité
  300 : au-dessus de `UserCheckerListener` (256) et du jugement de `cv` (128), qui n'a pas de sens sur un autre
  compte). Le compte n'est pas chargé par `UserProviderListener` (2048 et 1024), qui ne fait rien pour un JWT : le
  `UserBadge` de Lexik porte son propre chargeur, appelé au premier `getUser()` du passeport, celui de cet écouteur ;
  un compte supprimé échoue donc au même point qu'un compte recréé. Aucun `user_checker` n'est configuré aujourd'hui,
  mais un futur `UserChecker` qui refuserait un compte désactivé ou verrouillé ne doit jamais répondre avant le
  contrôle d'identité : sa réponse dirait quelque chose du compte recréé. Le
  consentement MCP, qui passe par ce firewall, est couvert. Rien n'est ajouté à lire : le passeport porte déjà le
  payload et le compte, comme pour `cv` ;
- **une revendication absente est servie** : un jeton émis avant le déploiement n'en porte pas, et le refuser ferait
  sauter chaque session ouverte à ce moment. La tolérance a une borne : l'arrêt du dernier pod d'avant
  #732 (un déploiement progressif, ou un `rollout undo`, peut encore signer des jetons sans `aid`), puis `token_ttl`
  (3600) + `clock_skew` (5). Les jetons de `lexik:jwt:generate-token` générés après le déploiement passent par
  `JWT_CREATED` et portent `cv` et `aid` ; un jeton généré par cette commande sur un pod d'avant #732 n'a pas `aid`, et
  avec `--ttl 0` pas d'`exp` non plus : la borne ne l'atteint pas, il reste servi jusqu'à ce que le suivi #784 retire
  cette tolérance. Une revendication présente
  qui n'est pas une chaîne est refusée ;
- **le refus est indiscernable d'un compte supprimé** : même statut, même corps
  (`{"code":401,"message":"Invalid credentials."}`), et le 401 d'une route protégée efface les deux cookies
  (amendement du 2026-10-29) ; une route publique sert l'anonyme. Aucun oracle « ce nom existe de nouveau ». Pour le
  compte supprimé, ce corps est celui que rend `AuthenticatorManager` tant que `expose_security_errors` vaut `none`
  (il masque la `UserNotFoundException`), valeur désormais épinglée en tête de `security.yaml` pour tous les
  environnements : avec `all`, le compte supprimé répondrait « Username could not be found. » ; `account_status` garde
  la `UserNotFoundException` masquée et ne démasque que les `AccountStatusException`, qui rendraient leur message. Le
  refus d'un autre compte n'est pas masqué : son exception rend le même message par son `getMessageKey()`. Ni cette
  valeur ni ce message ne se changent sans relire #732. Un écart de temps subsiste : un compte supprimé échoue au
  chargement, un compte recréé poursuit par la comparaison et l'écriture synchrone de la ligne d'audit, de l'ordre
  d'une ligne de journal, non mesuré. Accepté : il faut déjà détenir un JWT signé de l'ancien compte, et la gigue
  réseau le noie. Chaque refus est audité (`session-refused-for-another-account` : les deux identifiants, jamais le jeton ni le nom d'utilisateur).

Ce que cela ne change pas : `POST /api/logout` n'écrit toujours aucun état, et **le risque accepté ci-dessus reste** — un
jeton copié avant la déconnexion reste valable jusqu'à son `exp`, la clé de signature reste le coupe-circuit global, et
les conditions qui rouvrent la décision sont inchangées. Ce qui disparaît est un cas précis : un compte supprimé (par
exemple parce que compromis) puis recréé dans l'heure ne revit plus sous les anciens jetons. Un rafraîchissement de JWT
ajouté un jour devra reporter l'`aid` d'origine, comme le `cv` d'origine. Écarté : régler `user_id_claim` sur l'UUID, ce
qui oblige `getUserIdentifier()` à rendre l'UUID et touche `json_login`, le fournisseur en chaîne et l'accès de base.

## Alternatives écartées

- **`ROLE_GUEST` en dessous de `ROLE_USER`**, comme le recommandait l'ADR 0001. Rejeté pour la raison
  de D2 : `getRoles()` accordant `ROLE_USER` à tout compte, le jeton invité aurait dû contourner
  l'entité utilisateur, ouvrant un second chemin d'authentification. Le contournement d'un piège vaut
  moins que sa suppression.
- **Statu quo : créer le compte invité partagé et publier ses identifiants** sur la page de connexion.
  Strictement équivalent en pratique — tout le monde entre — mais moins honnête, puisque la forme
  suggère un contrôle d'accès, et plus coûteux, puisqu'il faut gérer un secret. Publier un mot de
  passe dans un dépôt public le grave par ailleurs dans l'historique pour toujours.
- **Compte invité partagé aux identifiants communiqués sur demande.** Restaure un vrai contrôle, mais
  ramène exactement le coût que l'ADR 0001 documentait, et conserve la friction que cette décision
  cherche à lever.
- **`ROLE_INVITED`** : nomme le chemin d'obtention. Le jour où ce droit s'accorde autrement qu'en
  invitant, le nom mentirait.
- **`ROLE_RECRUITER`** : nomme la personne, et exclut d'emblée un pair, un client ou un ancien
  collègue à qui le même accès serait légitime.
- **`ROLE_VERIFIED`** : collision avec un sens très répandu, celui de l'adresse de courriel confirmée.
  Un lecteur extérieur se tromperait, et ce site a vocation à être lu par des lecteurs extérieurs.
- **`ROLE_MEMBER`** : n'exprime pas l'octroi et suggère une communauté qui n'existe pas.
- **Ne rien changer et rendre le CV public.** Cohérent et défendable, mais contraire à l'objectif n°9,
  qui est une contrainte du projet et non une préférence d'implémentation.

## Clôture (2026-09-15)

Tout ce que cette décision demandait est en place, et ce qui manque n'est plus de l'ingénierie.

**Livré après la release `v0.9.0`**, sur les suites de la revue de sécurité du 2026-09-13 (issue #78) :

- le login-CSRF de D6 (issue #76, amendement ci-dessus) ; le décodage canonique du chemin dans
  les listeners `kernel.request` (issue #77, `CanonicalPath`) ; l'ancrage `(/|$)` de chaque règle
  d'`access_control` et le profil « palier de base » d'`ApiRouteExposureTest` (issue #78) ;
- l'échéance du jeton D6 observée côté frontend (`expiresAt` dans la réponse, minuterie, retombée
  sur 401) et « Terminer cet accès » (issue #65) ;
- la page d'administration des études de cas (issue #104, PR #178, 2026-09-15), la seule des deux
  ressources de D5 qui n'avait pas encore la sienne ;
- la fabrique unique des cookies d'authentification (issue #87, PR #179) : `BEARER` et
  `XSRF-TOKEN` n'ont plus qu'un seul lieu d'écriture, et un test compare les `Set-Cookie` réels
  du login, du palier de base et du logout.

**Les conséquences annoncées ont toutes été tirées** : `ApiRouteExposureTest` a son troisième
profil ; la migration Doctrine a porté les comptes existants à `ROLE_TRUSTED` ; l'objectif n°9 est
reformulé dans `CLAUDE.md` ; l'ADR 0001 est amendée ; la carte « Confidentialité » d'« À propos »
ne promet plus de compte invité (vérifié en production le 2026-09-15, FR et EN) ; l'en-tête distingue
trois états.

**Ce qui reste est éditorial, et hors dépôt.** Le mécanisme sans le contenu est « un bouton qui
ne donne rien » (coût assumé, ci-dessus) : les deux contenus de D5 attendent leur saisie dans le
backoffice — neuf sections pour le CV sans identité, sept études de cas dont trois attendent des
chiffres que seul l'auteur peut fournir — puis la suppression de l'entrée `[Exemple]` que le seed
laisse. Aucun compte n'a `ROLE_TRUSTED` hors `ROLE_SUPER` : c'est l'état attendu tant que personne
n'a été invité nominativement.

Le suivi par `tasks/plan.md` est terminé — ce plan est archivé, dans son état de clôture, sous
`.claude/specs/archive/2026-09-13-adr-0003-paliers-d-acces/plan.md` ; l'historique de cette ADR
reste lisible dans celui du fichier et dans les issues fermées du label `adr-0003`.
