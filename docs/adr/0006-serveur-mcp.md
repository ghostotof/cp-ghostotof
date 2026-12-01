# ADR 0006 — Serveur MCP : le portfolio interrogé par l'assistant de la personne qui le consulte

> **Vocabulaire.** Les termes sont ceux de [`CONTEXT.md`](../../CONTEXT.md), section « Accès MCP » :
> **serveur MCP**, **client MCP**, **connexion MCP**, **corpus nominatif**.

- Statut : **accepté** (2026-10-19), à mettre en œuvre — cadrage de l'issue #379, mise en œuvre par
  la spec 0007 (`.claude/specs/archive/2026-12-01-0007-mcp-server/0007-mcp-server.md`), en deux phases (paliers anonyme et de base, puis
  connexion MCP) ; amendé le 2026-10-20 (D7 : la révision sans session est servie, #664), le
  2026-10-21 (D7 : `subscriptions/listen` refusé, #675), le 2026-10-22 (D3 : découverte OAuth et
  autorisation différée, #646), le 2026-10-23 (D3 : `league/oauth2-server` sans son bundle, #647) et le
  2026-11-06 (D7 : `ignore` Dependabot et garde commun des épinglages, #731) et le 2026-11-10 (D7 :
  montée en `symfony/mcp-bundle` 0.15.0 et `mcp/sdk` 0.9.0, #731 ; D4 confirmée et D6 précisée par la
  même montée) et le 2026-11-13 (D3 : CIMD livré, un appel sortant synchrone depuis le point
  d'autorisation, #651 ; écart assumé aux ADR 0002 et 0004) et le 2026-11-30 (conséquences : la
  préprod ne lève la Basic Auth que sur les chemins appelés par un serveur, #653)
- Date : 2026-10-19
- Portée : `config/packages/mcp.yaml` (nouveau), `config/packages/security.yaml` (firewall dédié),
  `CsrfCookieRequestSubscriber` (une exclusion), `tests/Security/ApiRouteExposureTest.php`
  (`PUBLIC_PATHS`), un test d'exposition MCP symétrique (nouveau), les deux configurations nginx
  (zones `mcp` et OAuth), l'Ingress de préprod (phase 2), un objet Ingress pour les deux documents
  `/.well-known/` et leur entrée dans `RouterScopeTest` (`NON_API_PATHS`, phase 2), le journal d'audit de
  `Security/Authentication`, le frontend (page « Brancher votre assistant », puis consentement et
  « Mes connexions MCP »), `.github/dependabot.yml` (`ignore` de `symfony/mcp-*` et `mcp/*`, D7 amendée
  le 2026-11-06) et le garde commun des épinglages `backend/tests/Shared/SymfonyAiAndMcpPinsMatchTheLockTest.php`
  (D7, même amendement) ; **amende** l'ADR 0003 (D1) et l'ADR 0004 (D1, D3, alternatives
  écartées) ; objectifs n°8 (sécurité), n°9 (rien de nominatif sans `ROLE_TRUSTED`), n°11 et n°12

## Contexte

L'ADR 0004 avait d'abord retenu un serveur [MCP](https://modelcontextprotocol.io) pour sa phase 2,
puis l'a écarté le 2026-09-15 au profit de l'assistant de carrière, en le déclarant réouvrable. Deux
raisons l'avaient écarté : le besoin du moment était un assistant sur le site, sans rien à
installer ; et l'authentification d'un client MCP externe ne passe pas par le cookie `BEARER`.

L'assistant de carrière existe désormais (v0.19.0). Le serveur MCP revient pour un besoin distinct :
qu'une personne branche **son propre** assistant — Claude, ChatGPT, un IDE — sur le portfolio et
l'interroge, avec ses jetons à elle. Le site n'appelle aucun modèle : c'est la différence qui le
sort de la lettre de l'ADR 0004, sans le sortir de son esprit.

Trois faits, établis pendant le cadrage (2026-10-19), ont pesé sur les décisions :

1. **Un jeton fixe dans un en-tête n'est pas portable.** Claude Code, Cursor et VS Code en
   envoient ; ChatGPT jamais ; claude.ai et Claude Desktop seulement en bêta limitée, documentée
   comme un identifiant d'organisation, pas de personne ; l'AI Assistant de PhpStorm n'a que cela, et
   pas OAuth (ticket JetBrains LLM-25012, ouvert). Pour identifier une personne depuis claude.ai ou
   ChatGPT, OAuth 2.1 est la seule voie commune.
2. **Aucune brique de l'écosystème Symfony ne fait le travail seule.** `mcp/sdk` n'est qu'un
   serveur de ressources (son propre ADR exclut d'émettre des jetons), et en 0.8.1 la métadonnée
   `_meta.oauth` qu'il propage peut être complétée par le client. `symfony/mcp-bundle` 0.14.1 n'a
   aucune intégration d'autorisation. `league/oauth2-server-bundle` v2.0.0 gère PKCE et la
   révocation, mais ni DCR, ni CIMD, ni l'audience RFC 8707.
3. **La plomberie existante dicte le chemin.** L'Ingress n'envoie au backend que `/api` (`/mcp`
   servirait l'`index.html` du SPA) ; tout POST sous `/api` passe la garde CSRF double-submit ;
   le pod est en lecture seule, à deux réplicas (ADR 0005), alors que le store de session par défaut
   du bundle est un fichier sous `var/cache`.

## Décisions

### D1 — Un canal de lecture, qui ne sert rien qu'une route du même palier ne sert déjà

Le serveur MCP est en lecture seule et **n'appelle aucun modèle**. Chaque outil appelle le provider
public de la route correspondante, comme `CorpusRenderer` le fait déjà, et renvoie exactement sa
sortie : `structuredContent` égal à ce que sert la route, un `outputSchema` déclaré, et ce même JSON
sérialisé dans le bloc texte (la révision 2026-07-28 de la spécification le recommande pour la
compatibilité, et beaucoup de clients ne passent que ce bloc au modèle).

L'invariant est celui de l'assistant de carrière (ADR 0004 D7), étendu à tous les paliers : **le
serveur MCP ne sert rien qu'une route du même palier ne sert déjà**. Un test d'exposition symétrique,
construit comme `ApiRouteExposureTest`, l'impose dans les deux sens : chaque route de contenu de
`PUBLIC_PATHS ∪ BASE_TIER_PATHS` a un outil ou une exclusion justifiée par écrit, et chaque outil
correspond à une route existante du même palier. Ajouter un contexte de contenu fait échouer la
suite tant qu'on n'a pas choisi de l'exposer ou de l'exclure ; retirer une route fait échouer l'outil
orphelin. La revue des payloads demandée par l'issue se réduit ainsi à une règle vérifiée.

Deux précisions, apportées par la spec 0007 le 2026-10-19 :

- **« Exactement sa sortie », pour une collection.** La spécification MCP veut un objet pour
  `structuredContent` ; une route qui rend un tableau voit donc ce tableau enveloppé dans
  `{"items": …}`. C'est la seule transformation admise.
- **Deux outils sans route adossée**, dans une liste fermée et justifiée du test symétrique : l'adresse
  de la page publique du formulaire de contact (la route `/api/contact` est une écriture), et le
  corpus nominatif, dont `CorpusSourcesTest` fixe déjà les sources.

Le catalogue, ses noms et son prompt sont du ressort de la spec. Deux outils de l'issue d'origine
n'existeront pas : `get_experience`, qui est de la chronologie professionnelle, et
`list_projects` / `get_project`, le domaine n'ayant pas de notion de projet.

### D2 — Sans authentification : palier anonyme et palier de base (amende l'ADR 0003, D1)

Sans jeton, le serveur MCP sert les contenus des paliers anonyme **et de base**. C'est contraire à
la lettre de l'ADR 0003 (D1), qui définit le palier de base comme « publiable, non indexable » et
fait reposer la discrétion sur l'exigence d'une requête authentifiée.

Ce que cette discrétion protège tient toujours : ne pas remonter dans une recherche. Un moteur
n'indexe pas les réponses à des POST JSON-RPC, et le GET du transport n'ouvre qu'un flux
d'événements. Ce qui change, c'est qu'« exige une requête authentifiée » devient « exige un appel de
protocole » : un aspirateur conçu pour MCP lira ces contenus, comme il pouvait déjà le faire en une
requête par l'accès de base (ADR 0003 D1 : « un script obtient le jeton aussi facilement qu'un
humain »). L'ADR 0003 est amendée en ce sens.

### D3 — Palier de confiance : une connexion MCP, par OAuth 2.1 et par lui seul

Une personne du palier de confiance accorde à son client MCP une **connexion MCP**, qui lui ouvre
le corpus nominatif. Le mécanisme est **OAuth 2.1**, avec un serveur d'autorisation interne bâti sur
`league/oauth2-server-bundle` v2, complété de ce qui lui manque : métadonnées RFC 8414 et RFC 9728,
audience RFC 8707, page de consentement.

- **Un seul chemin.** Pas de jeton personnel en en-tête à côté d'OAuth : deux chemins
  d'authentification, c'est deux fois la surface d'autorisation, et c'est l'argument exact par lequel
  l'ADR 0003 (D2) a refusé un second chemin. L'AI Assistant natif de PhpStorm reste donc hors du
  palier de confiance tant que JetBrains n'a pas livré OAuth ; Claude Code, dans le terminal de
  l'IDE, y donne accès.
- **Enregistrement des clients : CIMD**, avec une liste de domaines autorisés contre le SSRF, plus
  des clients **pré-enregistrés** au backoffice. **Pas de DCR** : la spécification le déprécie, c'est
  un point d'inscription ouvert à tous, et le nom qu'un client y déclare n'est vérifié par personne.
- **Un seul scope**, `nominative:read` : il n'existe qu'un objet protégé.
- **Claude et ChatGPT** sont couverts, chacun par son mécanisme d'authentification différée : un 401
  avec `WWW-Authenticate` sur le `tools/call` de l'outil protégé, renvoyé avant le SDK, pour Claude ;
  des `securitySchemes` par outil et l'erreur `_meta["mcp/www_authenticate"]` pour ChatGPT. L'outil
  nominatif est donc **toujours listé**, et sa description dit qu'il exige une connexion MCP.
- **Durées de départ**, de la configuration et non de la décision : jeton d'accès 1 h, jeton de
  rafraîchissement 30 jours avec rotation à chaque usage (la spécification l'exige des clients
  publics), connexion expirée après 30 jours sans usage et au plus tard 90 jours après son octroi.

*Amendé le 2026-10-22 (#646).* Les deux questions ouvertes de la spec 0007 sont tranchées par la
recherche de la tâche 7 (`docs/research/2026-10-22-mcp-decouverte-oauth.md` et
`docs/research/2026-10-22-mcp-autorisation-differee.md`, expérience rejouable contre Claude Code).

- **Découverte : les deux documents à la racine, aux URL canoniques.** L'émetteur est
  `https://<site>/api/oauth` ; ses points d'autorisation, de jeton et de révocation restent sous
  `/api/oauth/…`. Les métadonnées sont servies par le backend à deux chemins exacts hors `/api` :
  `/.well-known/oauth-protected-resource/api/mcp` (RFC 9728) et
  `/.well-known/oauth-authorization-server/api/oauth` (RFC 8414 pur : S256, `none` comme méthode
  d'authentification au point de jeton, `client_id_metadata_document_supported`,
  `authorization_response_iss_parameter_supported`, aucun `registration_endpoint`). Un objet Ingress
  dédié les envoie au backend en chemins `Exact` ; chacun a son entrée justifiée dans `NON_API_PATHS`,
  son firewall et sa règle `access_control`. Le pointeur `resource_metadata` de chaque 401 désigne la
  même URL : une seule adresse par document, aucun miroir sous `/api`. **Aucun document OIDC** n'est
  publié. Le 404 du frontend sur tout autre chemin `/.well-known/` devient un invariant vérifié : une
  page HTML en 200 y arrête la découverte des clients. Pourquoi ce coût, refusé pour `/mcp` (alternatives
  écartées) : le pointeur seul ne suffit pas. Mesuré sur Claude Code, un `claude mcp login` lancé avant
  tout refus part de la racine, ne trouve rien et retombe sur un `POST /register` à la racine ; c'est
  aussi la seule configuration que documentent Claude et ChatGPT. Deux documents statiques en lecture
  ne coûtent pas ce que coûterait le point d'accès du protocole.
- **Autorisation différée : le 401 par défaut, l'erreur d'outil pour ChatGPT.** Sans jeton (ou au jeton
  refusé), l'appel de l'outil nominatif reçoit, avant le SDK et dans les deux ères du protocole, un 401
  `WWW-Authenticate: Bearer resource_metadata="…", scope="nominative:read"` (plus
  `error="invalid_token"` quand un jeton présenté est refusé). C'est la forme de la spécification, de
  l'extension MCP Apps et de Claude, qui ignore une erreur d'outil portant `_meta`. Quand la requête
  porte au moins une clé `_meta` préfixée `openai/`, le point avant le SDK la laisse passer, et l'outil
  rend un résultat `isError` portant `_meta["mcp/www_authenticate"]` (le même défi, complété de
  `error="insufficient_scope"` et d'un `error_description`) et un texte qui dit à la personne de
  connecter son compte : c'est ce que documente ChatGPT. Les outils déclarent leurs `securitySchemes`
  (`noauth`, ou `oauth2` avec `nominative:read`) ; leur place, en `_meta` seul ou aussi au premier
  niveau de l'outil, se tranche à la tâche 9 (tranché le 2026-10-24 : aux deux places, ci-dessous).
- **Ce critère est déclaratif, et c'est accepté parce qu'il ne décide d'aucun accès.** Aucun critère
  fiable, non déclaratif et commun aux deux clients n'existe ; les seuls non déclaratifs (certificat
  client mTLS d'OpenAI, plages d'IP publiées) sont propres à un fournisseur et coûteux. Le marqueur ne
  choisit que la **forme** du refus : l'ouverture du corpus reste décidée par le jeton seul (D4), et un
  test le fixe. Un client mal classé voit un refus sous l'autre forme, dont le texte dit quoi faire.
- **À vérifier en préprod** (tâche 14) : les URL réellement demandées par claude.ai, Claude Code et
  ChatGPT, la carte de connexion de chacun, et ce que ChatGPT fait d'un 401 — s'il le traite, la branche
  `openai/` peut disparaître.

*Amendé le 2026-10-23 (#647, décision de l'auteur).* Le serveur d'autorisation repose sur
**`league/oauth2-server` 9.4.1 seul, sans `league/oauth2-server-bundle`**, pinné en version exacte
comme le SDK (D7). Ce que le bundle aurait apporté ne servait pas, ou desservait :

- **une paire de clés RSA imposée**, pour signer des jetons d'accès JWT que ce serveur n'émet pas :
  un secret de plus à générer, publier et faire tourner, pour rien ;
- **un contrôleur d'autorisation à session**, qui garde la demande côté serveur entre l'autorisation
  et le consentement : l'API n'a aucune session (ADR 0005), et le consentement est une page du
  frontend qui renvoie la demande, que le serveur juge de nouveau ;
- **une persistance Doctrine qui stocke les identifiants en clair** et ignore la connexion MCP, à
  laquelle chaque code et chaque jeton doit se rattacher ;
- **son authentificateur**, que D4 écarte de toute façon (un authentificateur à nous, qui relit la
  connexion) ; et la révocation par la personne, absente des deux.

Ce qui en découle, et qui vaut décision :

- **Jetons d'accès opaques** : la chaîne remise au client est un identifiant aléatoire, stocké en
  base sous son empreinte SHA-256 seulement, comme les codes et les jetons de rafraîchissement.
  L'authentificateur de `/api/mcp` le retrouvera par cette empreinte et relira la connexion en une
  requête (D4, tâche 9 de la spec) ; aucune clé de signature n'existe.
- **La clé qui chiffre les codes et les jetons de rafraîchissement** (le format de league) est
  **dérivée d'`APP_SECRET`** sous son propre contexte (`cp-ghostotof/oauth-encryption/v1`), jamais le
  secret brut ni une clé à part. Une rotation d'`APP_SECRET`, ou un changement de ce contexte, rend
  illisibles les codes en vol et les jetons de rafraîchissement remis : chaque client MCP se
  reconnecte. Une rotation se décide et s'annonce.
- **L'« utilisateur » de league est la connexion MCP**, jamais le compte : un code ou un jeton meurt
  avec sa connexion, et le compte n'apparaît dans aucune charge remise au client.
- **Les URL publiques dérivent d'`APP_PUBLIC_API_BASE_URL`**, vide hors dev : vide, elle retombe sur
  `APP_FRONTEND_BASE_URL`, juste en préprod et en prod où l'API est servie sur l'origine du frontend ;
  seul le dev l'en sépare (nginx et Vite sur deux ports). La page de consentement suit toujours le
  frontend.

Le détail et les tests qui gardent ces choix sont dans `.claude/rules/mcp-oauth.md`.

*Tranché le 2026-10-24 (#648, décision de l'auteur).* Les `securitySchemes` de chaque outil sont
publiés **aux deux places** : dans `_meta["securitySchemes"]` et au premier niveau de l'outil dans
`tools/list`. `[{"type": "noauth"}]` pour les dix outils publics, `[{"type": "oauth2", "scopes":
["nominative:read"]}]` pour l'outil nominatif. Pourquoi les deux : la référence de l'Apps SDK
d'OpenAI lit le champ de premier niveau et tient `_meta` pour un miroir de rétrocompatibilité, destiné
aux clients qui ne lisent que lui ; et ChatGPT fige la liste des outils à l'approbation du connecteur,
si bien qu'une place manquante à la première publication ne se rattrape qu'à la main, chez chaque
personne. Attendre la préprod (tâche 14) pour savoir laquelle il lit aurait publié une liste
incomplète d'ici là. **Une seule source** : l'attribut `#[McpTool(meta: …)]` de l'outil ; le champ de
premier niveau en est relu, jamais déduit, et un outil qui n'en déclare pas fait échouer `tools/list`
(`-32603`) plutôt que d'être publié sans schéma ou avec un schéma inventé. Le coût : `Mcp\Schema\Tool`
0.8.1 ne connaît pas ce champ (ni la 0.9, qui ajoute `execution`), d'où un décorateur du registre
du SDK (`SecuritySchemesRegistry`), qui recopie chaque outil de la page avec le champ ajouté et
délègue tout le reste — l'appel d'un outil compris. Un test rougit si une montée du SDK ajoute au type `Tool` un champ que la recopie perdrait ;
une montée qui connaîtrait `securitySchemes` rendrait le décorateur inutile. Ces valeurs ne décident
d'aucun accès (D4) : elles disent à ChatGPT quand proposer la liaison du compte.

*Amendé le 2026-11-13 (#651, tâche 12 de la spec 0007).* Le CIMD (*Client ID Metadata Documents*,
`draft-ietf-oauth-client-id-metadata-document-03`) est livré : un client **déclaré** n'a aucune ligne
`mcp_client` avant sa première approbation ; son `client_id` est l'adresse https d'un document JSON
public qui donne son nom et ses redirections. Le détail et les tests sont dans
`.claude/rules/mcp-oauth-cimd.md`.

- **L'autorisation juge le document, les points de jeton jugent la ligne.** Le point d'autorisation
  récupère le document (cache, quota et bornes ci-dessous) et juge la demande sur lui. **Le client est
  écrit à l'approbation** (`registration = 'cimd'`, dans la transaction qui ajoute la connexion) ;
  `/api/oauth/token`, le rafraîchissement et `/api/oauth/revoke` ne lisent que cette ligne et **ne font
  jamais d'appel sortant** : un point de jeton qui irait chercher une adresse pour quiconque y poste
  serait un SSRF et un oracle de latence. Le client **pré-enregistré** gagne toujours : si une ligne
  de ce mode existe, rien n'est récupéré et league la juge comme avant.
- **Une liste de domaines, versionnée** (`app.mcp.cimd.allowed_domains` : `claude.ai`, `chatgpt.com`),
  jamais lue d'une variable d'environnement et la même partout ; une égalité exacte, jamais un sous-domaine
  implicite ; vide, elle éteint le CIMD. Le domaine « vérifié » de la page de consentement est l'hôte
  seul, ce qui n'est vrai que parce que la liste ne nomme que des hôtes dont **tous** les documents
  appartiennent à un seul éditeur : **jamais un hôte partagé entre plusieurs comptes** (contenu
  d'utilisateur, hébergeur de code ou de fichiers). La page dit aussi l'adresse du document et le nom
  **déclaré** (« non vérifié ») ; le tout est du texte, jamais du HTML.
- **Écart assumé aux ADR 0002 et 0004.** `GET /api/oauth/authorize` est une route que **tout anonyme
  peut appeler** et elle part, de façon **synchrone**, chercher un document chez un tiers : c'est ce que
  la décision n°2 de l'ADR 0002 (l'API ne sert que du local, aucun tiers dans le chemin d'une requête
  publique) et la D2 de l'ADR 0004 (aucun appel à un fournisseur dans un chemin de rendu public, règle
  étendue de l'ADR 0002) écartaient. Le `client_id` est choisi par l'appelant : l'ensemble des documents
  n'est pas connu d'avance, aucun CronJob ne peut les précharger, et c'est la demande d'autorisation qui
  porte l'adresse. L'écart est **borné** : la liste de domaines (deux hôtes, vérifiée avant toute
  récupération et sans coût pour tout autre) ; un quota par adresse (10 récupérations par 10 minutes,
  une IPv6 comptée par son /64), un plafond commun (100 par 10 minutes) et un compteur par client déjà
  connu (10 par 10 minutes), consommés au **cache manqué** seulement ; un cache (pool `cache.mcp_client_metadata`,
  300 à 3 600 s, le corps brut relu et revalidé à chaque lecture) ; 5 120 octets au plus, comptés sur le flux ;
  2 s de délai, 3 s au total, aucune redirection, aucun proxy ; une résolution DNS qui est la nôtre, des
  adresses toutes publiques, la connexion épinglée sur l'adresse vérifiée, et un filet sur un transport
  propre. La requête ne transmet rien de la personne : ni son adresse, ni son compte, seulement l'adresse du
  serveur et son `User-Agent`.
  Ce qui reste vrai de l'ADR 0004 : aucun appel à un modèle, et le document n'ouvre aucun accès (le
  corpus nominatif exige toujours une personne du palier de confiance qui approuve sur la page de consentement).
- **Les refus.** Un document faux est un refus définitif (`invalid_client`, 401, comme un client
  inconnu) ; un quota atteint (429), un hôte ou un réseau indisponible (503) sont transitoires
  (`temporarily_unavailable`, sans redirection) ; **la cause n'est jamais rendue au client**. Chaque
  refus de document ou de récupération est inscrit au journal d'audit (`mcp-client-metadata-refused` : l'hôte,
  la cause et l'adresse du demandeur comme tout événement du journal ; jamais l'adresse du document,
  l'identifiant ni le corps) ; un hôte hors liste n'écrit rien
  (il est choisi librement par un anonyme). Sur la page de consentement, le refus de la **lecture**
  offre un bouton pour recommencer (`consent-reload`) ; celui de la **décision** n'en a pas, les boutons
  Autoriser et Refuser servant de nouvel essai.

**Limites acceptées** (chacune est testée ou écrite en regard dans la règle) :

- **Un document retiré ou modifié n'arrête pas une connexion déjà accordée** : elle vit jusqu'à son
  échéance ou sa révocation. De même, retirer un domaine de la liste arrête les nouvelles autorisations,
  pas les connexions existantes.
- **Le quota est par adresse** (une IPv6 par son /64) : une attaque distribuée fait partir autant de
  récupérations qu'elle a d'adresses ou de /64, chacune vers un domaine de la liste, chacune d'au plus
  3 secondes et 5 120 octets. Les autres limiteurs du site comptent encore une IPv6 par adresse entière
  (suivi : #775).
- **Le plafond commun** (`mcp_client_metadata_global`, 100 par 10 minutes) **s'épuise à dix sources**
  (dix IPv4, ou dix /64 d'un même /48) ; il refuse alors le **premier** enregistrement d'un client jamais
  vu. Un client déjà enregistré passe par la voie des clients connus, bornée par le quota de son appelant :
  son compteur (`mcp_client_metadata_known_client`, 10 par 10 minutes) ne borne rien, **il décide qui
  paie** — ses dix premières récupérations de la fenêtre passent hors du plafond, les suivantes le paient.
  Les connexions accordées et les documents en cache ne sont pas touchés.
- **Le compteur d'un client connu est épuisable par quiconque le nomme** (son `client_id` est public ; une
  seule adresse suffit). **Il ne bloque jamais le client à lui seul** : plein, il renvoie la voie sur le
  plafond commun. Fermer la porte à un client connu demande de saturer le plafond **et** son compteur ; un
  client connu n'est jamais plus refusé qu'un inconnu. Le total reste borné : plafond commun plus dix par
  client approuvé, par fenêtre. *Écarté* : un verrou par client (une récupération à la fois), au prix d'une
  concurrence entre processus.
- **Deux courses** entre le coup d'œil à un compteur (`consume(0)`) et sa consommation : l'unité déjà prise
  au quota de l'appelant peut être perdue si le plafond se remplit entre-temps (sous saturation, chaque
  essai peut y perdre une unité), et le plafond peut prendre l'appel sans reprendre d'unité au quota quand le
  compteur d'un client connu se remplit. Accepté : ces cas ne se produisent que plafond plein ; fermer la
  fenêtre demanderait un verrou commun aux limiteurs, hors de proportion.
- **La clé constante `global` est un point chaud** : un verrou advisory et une ligne de `cache_items`
  communs à tous les pods, pris deux fois sur chaque cache manqué d'un client inconnu (≈ 3 ms par
  récupération). **Un appelant refusé par son propre quota touche quand même cette clé** (le coup d'œil
  précède le quota) : la zone nginx `oauth` borne déjà le débit par adresse, et un attaquant gagne plus à
  prendre un /64 neuf qu'à insister sur un /64 épuisé.
- **Pas de cache négatif** : un document invalide ou un refus n'est jamais gardé (draft §6.2), donc chaque
  essai coûte une récupération et une unité de quota. **Pas de requête unique sur un cache manqué** :
  N requêtes simultanées pour un même `client_id` lancent N récupérations. **`no-store`, `no-cache` et
  `max-age=0` sont lus comme absents** : le document est quand même gardé 300 s.
- **La liste est vérifiée à trois endroits** (l'admission, le résolveur, le récupérateur) : défense en
  profondeur ; toute évolution de sa sémantique se fait aux trois.
- **Les trous de `EmbeddedIpv4` ne valent que pour la clé du quota** : elle ne reconnaît ni le préfixe NAT64
  à usage local `64:ff9b:1::/48` (RFC 8215), ni les préfixes NAT64 propres à un réseau (la place de l'IPv4
  y dépend de la longueur choisie par l'opérateur), ni Teredo (`2001::/32`, quasi éteint) ; des clients
  derrière un tel traducteur ou un même serveur Teredo partagent un /64 au quota. La **politique d'adresses**
  (`PublicAddressPolicy`) refuse toutes ces plages : aucune n'ouvre une sortie vers un réseau privé.
- **Le blocage du filet de transport se lit `unreachable`** au journal d'audit, pas `address-blocked` : son
  exception n'a pas de type propre et son message n'est pas lu.
- **Le résolveur natif n'a pas de test** dans la suite (son essai est celui de la préprod, tâche 14) **et
  n'a aucun délai propre** : `dns_get_record()` suit `resolv.conf`, hors des 3 s. Un DNS lent d'un domaine
  autorisé retient un worker FPM ; la liste réduit le scénario à une panne du DNS de `claude.ai` ou de
  `chatgpt.com`. À mesurer en préprod, qui décidera d'un `dnsConfig` du pod.
- **Un document qui omet `token_endpoint_auth_method` est refusé** (RFC 7591 §2), **un hôte IPv6 seul**
  aussi, ainsi qu'un `client_id` portant un port ; **un document dont une seule redirection est irrecevable
  est refusé en entier**. Si ChatGPT en déclare une que le serveur refuse, à rediscuter à l'essai de la
  tâche 14.
- **Le nom affiché dans « Mes connexions MCP » est celui du dernier accord** donné à ce client, par
  quiconque : la ligne `cimd` est partagée entre les comptes qui l'approuvent.

### D4 — L'identité vient du firewall Symfony, vérifiée en base à chaque requête

Le jeton est validé par un authentificateur Symfony, sur un firewall dédié à `/api/mcp`, sans état,
**qui n'accepte jamais de cookie**. À chaque requête authentifiée, le jeton est relu en base et le
compte rechargé : une connexion révoquée, ou un compte qui perd le palier de confiance, cesse
d'ouvrir le corpus à la requête suivante. C'est ce que la connexion MCP promet (« effet immédiat »),
et c'est précisément ce que le JWT du site ne fait pas (ADR 0003, risque accepté du 2026-09-21).

- **Jamais `_meta.oauth`, jamais les middlewares d'autorisation du SDK.** L'outil lit l'identité par
  `Security`, rien d'autre. Cela écarte la métadonnée complétable par le client, l'URL de métadonnées
  construite depuis l'en-tête `Host` et le tout-ou-rien d'`AuthorizationMiddleware`, et la phase 2
  n'attend pas un bundle compatible avec `mcp/sdk` 0.9. *Confirmé le 2026-11-10 (#731), à la montée en
  0.9.0 :* rien de la phase 2 n'en dépendait, et les middlewares d'autorisation que la 0.9 refond
  (`AuthorizationMiddleware`, `ProtectedResourceMetadataMiddleware`) restent inutilisés — la fabrique
  du bundle 0.15.0 ne construit que le CORS et la protection contre le rebond DNS du SDK, et le projet
  n'en câble aucun autre.
- **Pourquoi pas de cookie.** `/api/mcp` doit être exclu de la garde CSRF, puisqu'un client MCP ne
  porte pas de jeton XSRF. Cette exclusion n'est sûre que si le canal ne s'authentifie jamais par
  cookie : sinon une page tierce ferait lancer au navigateur d'une personne de confiance des requêtes
  MCP portant son `BEARER`.
- **Le coût est d'une requête SQL**, jointure jeton, compte et rôles, devant une réponse qui prend
  des secondes du côté du modèle ; les appels sans jeton n'en paient aucune. Un test compte les
  requêtes d'un `tools/call` authentifié, et aucune écriture hors session n'y est admise : le
  **dernier usage** d'une connexion se met à jour au rafraîchissement du jeton (au plus une fois par
  heure), pas à chaque appel. Une purge planifiée retire les jetons expirés.

### D5 — Le corpus nominatif part vers le fournisseur que la personne a choisi

Au palier de confiance, le serveur MCP sert le **corpus nominatif** — le texte que rend
`CorpusRenderer` pour l'assistant de carrière — et un **lien vers la page du site** où se télécharge
le CV, jamais le PDF lui-même. Le lien ne révèle rien à qui ne s'y est pas connecté.

Ce corpus quitte alors le site vers le fournisseur d'IA du client MCP : Anthropic, OpenAI ou un
autre. L'ADR 0004 (D3) interdit au **site** d'envoyer le CV nominatif ailleurs que chez son hébergeur.
Sa lettre ne couvre pas ce cas, où c'est la personne qui l'envoie, mais son esprit le refuse : la
décision est donc écrite plutôt que tue. Elle est acceptée parce qu'elle n'étend pas ce que la
personne peut faire : du palier de confiance, elle télécharge déjà le PDF et peut le confier à
l'assistant de son choix. Le serveur MCP raccourcit ce geste, il n'en crée pas un nouveau.

En contrepartie, **chaque lecture nominative est inscrite au journal d'audit** : compte, connexion
MCP, client, horodatage, outil. Savoir à qui le CV a été ouvert est la raison d'être de l'octroi
nominatif (ADR 0003 D1), et une lecture par un client MCP est moins visible qu'un téléchargement.

### D6 — Aucun état sur le pod, aucune écriture par appel

- **Session MCP** : store `cache` du bundle, sur un pool DBAL dédié (ADR 0005 D1). Le store par
  défaut, un fichier sous `var/cache`, ne fonctionne pas sur un disque en lecture seule à deux
  réplicas ; le store en mémoire n'est pas partagé.
- **Débit** : une zone nginx `mcp` (de l'ordre de 60 requêtes par minute et par IP, avec rafale) et
  une zone pour les points OAuth, du niveau de `login`. La limite est par pod, donc environ le double
  en effectif ; un limiteur Symfony serait partagé, mais il ferait une écriture et un verrou
  PostgreSQL à chaque appel, et un client MCP en fait plusieurs par question.

*Précisé le 2026-11-10 (#731), à la montée en `mcp/sdk` 0.9.0.* « Aucune écriture par appel » est
**tenue pour l'authentification** (aucune écriture par appel pour l'authentification : D4, le dernier
usage d'une connexion ne s'écrit qu'au rafraîchissement du jeton), **avec une écriture de session par
requête** : le SDK réécrit la session à la fin de chaque `POST` qui la porte
(`Protocol::handleMessages()`). Le coût est mesuré et épinglé par `McpEndpointTest::testAToolCallCostsAFixedNumberOfSessionStatements`,
sur une session anonyme : un `tools/call` fait **trois lectures et une écriture** de la ligne de
session, dans l'ordre lecture, lecture, écriture, lecture — le contrôle d'existence de l'identifiant
reçu, celui que `Session::save()` refait avant d'écrire, l'écriture, la vidange de la file des messages
qu'initie le serveur, vide ici, donc pas réécrite. En 0.8.1, la réponse passait par cette file, que la
vidange réécrivait vidée : une seconde écriture. Une montée du SDK peut changer ce coût : le test le
dit, et cette précision le suit ; un verrou de session (#762, hors de cette montée) ajouterait un
contrôle d'existence à la réception. Le détail est dans `.claude/rules/mcp-sessions.md`.

### D7 — `symfony/mcp-bundle` seul, pinné en version exacte (amende l'ADR 0004, D1)

Le serveur repose sur `symfony/mcp-bundle` et des services `#[McpTool]`, sans `api-platform/mcp`.
Celui-ci ne réexpose pas les opérations existantes : il faut déclarer des opérations MCP à part,
qui n'héritent pas du contexte de la `Get` sœur — le payload ne serait donc pas garanti identique, ce
qui défait D1 —, il installe `symfony/object-mapper` sur toutes les opérations, exige
`symfony/expression-language` et un format MCP configuré, et ses outils semblent échapper au filtre
`registry` du serveur.

`symfony/mcp-bundle` (0.14.1) et `mcp/sdk` (0.8.1) sont **pinnés en version exacte** tant qu'ils sont
en 0.x. La règle de l'ADR 0004 (D1), écrite pour `symfony/ai-*`, s'étend à `symfony/mcp-*` et à
`mcp/*` : même monorepo, même namespace `Symfony\AI\`, même absence de promesse de compatibilité —
`mcp/sdk` 0.9.0 est sortie avec une série de ruptures la veille de cette décision. Les versions en
vigueur sont celles de l'amendement du 2026-11-10 ci-dessous.

*Amendé le 2026-10-20 (#664).* Le SDK 0.8.1 sert, sur le même point d'accès, la révision du protocole
sans session (`2026-07-28`) à côté de celles qui s'ouvrent par un `initialize`. Elle est **servie et
journalisée**, pas refusée : le bundle ne sait la refuser qu'en épinglant le `initialize` sur une seule
révision (`protocol_versions`), ce qui fermerait le serveur aux clients d'une autre. Ce qui en découle :
le journal d'appels la lit de l'échange HTTP, faute d'événement du SDK ; le 401 différé de la phase 2
reconnaît l'outil nominatif sous ses deux formes ; `subscriptions/listen`, qui tient un worker 30 s,
est à borner dans l'application (#675).

*Amendé le 2026-10-21 (#675).* `subscriptions/listen` **n'est plus servi** : le serveur le refuse avant
le SDK, quelle que soit la révision (400, `-32601` avec l'identifiant de la requête), et n'annonce plus
aucune notification — ni `listChanged` (outils, prompts, ressources), ni `logging`. Le SDK les déduisait
de la seule présence d'un répartiteur d'événements, sans aucun bus pour les porter ; le catalogue ne
change qu'au déploiement. Écartées : une durée de flux courte (un client conforme se réabonnant à chaque
fin de flux épuiserait la zone de débit de son IP) et le refus seul avec `listChanged` toujours annoncé
(une capacité annoncée, puis refusée). Servir à nouveau une notification demande d'abord un bus, puis la
levée de ce refus, dans le même changement. La borne nginx de connexions simultanées (deux par IP et par
pod) est gardée en défense en profondeur. Le détail est dans `.claude/rules/mcp.md`.

*Amendé le 2026-11-06 (#731).* Dependabot **n'ouvre plus de PR de montée** pour `symfony/mcp-*` ni
`mcp/*` (`ignore` de `.github/dependabot.yml`, comme pour `symfony/ai-*`, ADR 0004 D1 : les trois motifs du
garde ci-dessous) : en 0.x une version qui casse compte pour lui comme une « minor », que le groupe
`backend-minor-patch` proposerait en lot et dont la PR réécrirait le pin exact. L'`ignore` ne retire en principe que
ces montées de version, pas les PR de sécurité : selon la documentation de GitHub, « Dependabot options
reference » (<https://docs.github.com/en/code-security/dependabot/working-with-dependabot/dependabot-options-reference#target-branch->), les options d'un bloc qui porte `target-branch`, `ignore` compris
(section `#ignore--`), « no longer apply to security updates » ; le bloc Composer visant `develop`, son
`ignore` ne les filtre pas, qu'elles restent coupées (aujourd'hui, `tools/github-settings.sh`) ou soient
réactivées — lu, non mesuré, à vérifier sur le dépôt avant toute réactivation (détail dans `.claude/rules/backend-outillage.md`). Les alertes restent
actives, et `composer audit --no-dev` bloque la CI. Les nouvelles versions se lisent à la main : `composer outdated`
ne prend qu'un argument, un nom ou un motif, d'où `composer outdated --direct | grep -E
'^(symfony/(ai|mcp)-|mcp/)'` pour les trois familles ; cette veille est suivie dans #764. Le pin lui-même
est désormais gardé en commun avec `symfony/ai-*` : `backend/tests/Shared/SymfonyAiAndMcpPinsMatchTheLockTest.php`
exige, pour tout `symfony/ai-*`, `symfony/mcp-*` et `mcp/*` du verrou, une contrainte exacte égale à la
version verrouillée (pré-version exacte comprise, jamais une branche), dans le `require` (le `require-dev`
pour un paquet que le verrou n'installe qu'en développement), le bundle et le SDK restant des paquets de
production ; `McpEndpointTest` ne garde plus que `league/oauth2-server` et `defuse/php-encryption`. Cet
`ignore`, que la règle du garde D8 (`.claude/rules/mcp-prompt-d8.md`) donnait pour une alternative
écartée, est donc adopté, pour cette autre raison : les montées de ces paquets se font à la main, sur une
branche du dépôt, dont le run lit le vrai nom avec le secret du dépôt. Les
versions ne changent pas ici (`symfony/mcp-bundle` 0.14.1, `mcp/sdk` 0.8.1) : leur montée fait l'objet
d'un changement distinct.

*Amendé le 2026-11-10 (#731) — montée en `symfony/mcp-bundle` 0.15.0 et `mcp/sdk` 0.9.0.* Les deux
paquets montent ensemble, **toujours pinnés en version exacte** (`"symfony/mcp-bundle": "0.15.0"`,
`"mcp/sdk": "0.9.0"`) : le bundle 0.15.0 exige `mcp/sdk ^0.9`. La règle elle-même ne change pas, et le
garde commun des épinglages la tient. La raison : l'avis GHSA-f4rf-6ghj-mhr6 (PKSA-s52d-n7sx-trsg), qui
vise `mcp/sdk` >=0.8.0,<0.9.0, faisait échouer `composer audit` en CI ; l'exposition réelle du projet
est instruite à part, avec le corps de la PR. La montée a suivi ce qu'elle exige : changelogs et diffs
relus, ruptures classées une à une (note `docs/research/2026-11-06-montees-epinglees-731.md`,
sections 3 à 5), puis les décisions de l'auteur du 2026-11-06 (section 7 de la note) appliquées :

- **`allowed_origins` dérivé d'`APP_FRONTEND_BASE_URL`** (décision du 2026-11-10, qui précise celle du
  2026-11-06 : une origine par environnement, rien en dur) : l'origine du site est admise, un `Origin`
  envoyé qui n'est ni celle-là ni celle de la requête est refusé en 403, et la variable doit rester une
  origine dans chaque environnement (`.claude/rules/mcp.md`, « Host and Origin check »).
- **503 au `GET` aussi** quand le contrôle d'existence du store de sessions lève, comme le SDK au `POST` :
  la session existe peut-être, le client réessaie au lieu de se réinitialiser
  (`.claude/rules/mcp-sessions.md`). **Ce 503 n'est pas atteint en production**, mesuré : derrière le pool
  DBAL, l'adaptateur de Symfony Cache attrape lui-même l'échec de la requête et répond « absente »
  (`AbstractAdapterTrait::hasItem()`), si bien qu'une panne de PostgreSQL donne un 404 au `POST` comme au
  `GET` ; le 503 exige un cache dont `has()` lève. Limite acceptée par l'auteur le 2026-11-10, suivie par
  #770.
- **Une session trop grosse est servie, son identifiant n'existe pas** : la réponse arrive, la requête
  suivante sous cet identifiant reçoit 404, au `POST` comme au `GET` (`.claude/rules/mcp-sessions.md`).
- **La borne de la réponse en file est retirée** : la réponse d'un `POST` ne passe plus par la session,
  et un corpus nominatif très gros est servi en entier (effet confirmé par l'auteur le 2026-11-10).
  **Le lien session ↔ connexion est gardé, en défense en profondeur** : sa raison d'origine est tombée
  avec la file, ce qu'il garde encore est écrit dans `.claude/rules/mcp-sessions.md`.
- **Le journal de l'ère sans session** s'écrit sur les événements que le SDK émet désormais pour elle
  aussi : `declaredClient` est lu dans le `RequestMeta` de la session, et `durationMs` mesure le
  traitement du message dans les deux ères (`.claude/rules/mcp-journaux.md`).
- **La validation du `structuredContent`** : le SDK valide la sortie de chaque outil contre son
  `outputSchema`, et remplace une sortie non conforme par une erreur d'outil. Effet sur D1 : un outil
  ne sert toujours rien que sa route ne serve, mais il peut alors servir moins — une erreur au lieu de
  la sortie, jusqu'à la correction du schéma ou de la route. C'est un défaut à nous, que les tests de
  conformité rencontrent les premiers, et le résumé de l'erreur ne cite aucune valeur de la sortie
  (`.claude/rules/mcp.md`, « A tool serves exactly what its route serves »).
- **Hors périmètre, décidé** : le verrou de session du bundle 0.15 (`session.lock`, #762) et la 1.0
  (#763).

D4 en sort confirmée et D6 précisée (encadrés ci-dessus).

### D8 — Rien ne nomme l'auteur hors du corpus nominatif

Aucune description d'outil, aucun prompt, ni le champ `instructions` du serveur ne nomme l'auteur :
ils parlent de « l'auteur du site ». Ce que le serveur dit de lui-même est lu par n'importe quel
client, donc au palier anonyme ; seul le corpus nominatif, au palier de confiance, porte une identité.

**Exceptions acceptées** (liste fermée, chacune décidée par l'auteur ; la garde D8 de la spec 0007
les admet nommément, et refuse tout le reste) :

| Ce qui est publié | Valeur | Décision |
|---|---|---|
| Nom du serveur (`serverInfo.name`) | `cp-ghostotof` | 2026-10-19, relecture de la tâche 1 (#640) : le nom reprend celui du domaine, déjà public ; l'audit relevait que « cp » peut se lire comme des initiales. Acceptée **pour ce serveur uniquement** : un autre serveur MCP ne s'en prévaut pas. |
| Sortie de `get_contact_info` (`contactPageUrl`, et le bloc texte qui la répète) | `<APP_FRONTEND_BASE_URL>/<langue>/contact` | 2026-10-20, relecture de la tâche 3 (#642) : l'adresse est sur le domaine du site, déjà public, pour la même raison que le nom du serveur. La garde lit la sortie des outils sans route, que le serveur écrit lui-même : celle des outils adossés reste le contenu de leur route (D1). |
| Défi d'authentification de `/api/mcp` : l'URL des métadonnées de la ressource, `resource_metadata` (l'en-tête `WWW-Authenticate` du 401 différé, celui du 401 d'un Bearer refusé, et `_meta["mcp/www_authenticate"]` du refus de `get_nominative_corpus` sans connexion) | `Bearer resource_metadata="<base publique de l'API>/.well-known/oauth-protected-resource/api/mcp", scope="nominative:read"` dans l'en-tête du 401 différé ; le même suivi de `, error="invalid_token"` dans l'en-tête du 401 d'un Bearer refusé, que reçoit tout appelant anonyme présentant `Authorization: Bearer x` (relecture finale de #648) ; dans le `_meta`, exactement `Bearer resource_metadata="<base publique de l'API>/.well-known/oauth-protected-resource/api/mcp", scope="nominative:read", error="insufficient_scope", error_description="An MCP connection to the site is required to read the nominative corpus"` | 2026-10-24, tâche 9 (#648), décision 3 de l'auteur : l'URL est sur le domaine du site, déjà public, comme celle de `get_contact_info` ; un client ne trouve le serveur d'autorisation que par elle (RFC 9728). Admise aux trois chemins du défi et pour sa valeur exacte. La sortie authentifiée de l'outil nominatif, le corpus, n'est jamais lue par la garde : elle nomme l'auteur, c'est son objet. |

Ce que le serveur dit de lui-même couvre aussi ce qu'il écrit hors des listes : ses messages d'erreur
(outils, prompts) et la sortie des outils sans route. La garde cherche le nom, ses mots, ses formes
accolées et les initiales (en capitales, ou en tête d'un identifiant comme `cp-…`), ce qui donne son
effet à l'exception du nom du serveur.

### Ce qui n'est jamais négociable

- Un outil qui sert un contenu qu'aucune route du même palier ne sert, ou un champ que cette route
  ne sert pas.
- Un appel à un modèle depuis le serveur MCP.
- Un cookie accepté par le firewall de `/api/mcp`, ou une identité lue ailleurs que dans `Security`.
- Un second chemin d'authentification vers le corpus nominatif à côté d'OAuth.
- Un marqueur déclaratif de la requête (`_meta["openai/…"]`, `clientInfo`, `User-Agent`) qui décide
  d'un accès, au lieu de la seule forme d'un refus.
- Une connexion MCP qui survit à sa révocation ou à la perte du palier de confiance.
- Une lecture nominative absente du journal d'audit.
- Le nom de l'auteur dans ce que le serveur publie de lui-même, hors des exceptions listées sous D8.
- Un `^` sur `symfony/mcp-*` ou `mcp/*` tant qu'ils sont en 0.x.

## Conséquences

- **Une route publique de plus**, `/api/mcp`, avec son entrée justifiée dans `PUBLIC_PATHS`, une
  exclusion dans `CsrfCookieRequestSubscriber`, et un test qui vérifie qu'elle répond en GET
  (l'AI Assistant de PhpStorm échoue en 405 sur les serveurs qui le refusent).
- **Un test d'exposition de plus** (D1), et un test qui compte les requêtes SQL (D4).
- **Un pool de cache de plus**, pour les sessions MCP, sur DBAL ; une ligne par `initialize`, avec
  une durée de vie d'une heure.
- **Le CIMD** (D3, amendement du 2026-11-13) : une migration additive (`mcp_client.registration`), un
  pool de cache (`cache.mcp_client_metadata`) et trois limiteurs de plus dans la table `cache_items`
  existante, **une sortie réseau** (les pods du backend doivent résoudre et joindre `claude.ai:443` et
  `chatgpt.com:443`) et un événement d'audit de plus (`mcp-client-metadata-refused`).
- **Deux zones nginx de plus**, dans les deux configurations miroirs.
- **Un serveur d'autorisation OAuth** dans le backend (phase 2) : tables de clients, de codes et de
  jetons, deux pages frontend (consentement, « Mes connexions MCP »), une vue backoffice de toutes
  les connexions, un CronJob de purge des jetons expirés, une zone nginx.
- **Deux routes publiques hors `/api`** en phase 2, les documents de métadonnées OAuth (D3, amendement
  du 2026-10-22), chacune avec son entrée justifiée dans `NON_API_PATHS`, son firewall et sa règle
  `access_control`, et un objet Ingress à deux chemins `Exact` dans chaque environnement ; le 404 du
  frontend sur le reste de `/.well-known/` devient un invariant vérifié.
- **La préprod lève Basic Auth sur les seuls chemins qu'un serveur appelle** (précisé le
  2026-11-30, #653) : `/api/mcp`, `/api/oauth/token` et `/api/oauth/revoke` (objet Ingress de
  préprod `cp-ghostotof-mcp-oauth`, trois chemins `Exact`), plus les deux documents `/.well-known/`
  (objet de base, #647). Basic Auth et Bearer se disputent l'en-tête `Authorization`, et un client
  MCP ne sait pas répondre à un défi Basic. `/api/oauth/authorize` et la page de consentement,
  ouverts dans le navigateur de la personne, restent derrière la Basic Auth comme le reste de la
  préprod. La liste fermée est gardée par `PreprodBasicAuthScopeTest` et sondée par l'audit
  (`k8s/README.md` §2bis). Ce qui y est servi sans jeton est publiable par construction (règle C1
  de `k8s/README.md` §2bis), et le nominatif exige un compte de préprod ; mais du code non encore publié
  devient joignable sur ces chemins. À revoir quand l'accès VPN à la préprod (#339) aboutit.
- **Une page publique bilingue** « Brancher votre assistant » dès la phase 1 (URL, configuration
  pour Claude Code, Claude Desktop et claude.ai, ChatGPT, Cursor, PhpStorm), complétée en phase 2.
- **Les ressources MCP** (le CV sans identité en Markdown, le corpus nominatif comme ressource, un
  `resource_link` dans les outils) font l'objet d'une issue de suivi, juste après la phase 2.
- **Une issue de suivi** surveille les tickets JetBrains LLM-25012 (OAuth) et IJPL-226161 (CIMD),
  pour ouvrir le palier de confiance à l'AI Assistant de PhpStorm le jour où ils sont livrés.
- **Le registre RGPD** (`docs/rgpd/registre-traitements.md`) reçoit les traitements nouveaux : le
  journal des appels d'outils (IP tronquée), puis en phase 2 les connexions MCP et leurs lectures
  nominatives au journal d'audit.
- **La numérotation** : l'accès VPN à la préprod (#339) évoquait un « ADR 0006 » sans l'avoir écrit ;
  il prendra le numéro suivant.

## Alternatives écartées

- **Le palier anonyme seul.** Le plus conforme à l'ADR 0003 telle qu'écrite, mais le contenu exposé
  serait trop mince pour qui s'interroge sur un profil, et la discrétion du palier de base tient sans
  l'authentification (D2).
- **Un jeton personnel en en-tête**, seul ou à côté d'OAuth. Très simple, révocation triviale ; mais
  inutilisable depuis claude.ai et ChatGPT, et à côté d'OAuth un second chemin (D3).
- **DCR**, pour Junie ou Cursor : déprécié par la spécification, ouvert à tous, et l'intérêt pour
  Junie n'est que probable — aucune documentation ne le confirme.
- **`omouren/mcp-oauth-bundle`** : il couvre ce qui manque à league (RFC 8414/9728, CIMD, RFC 8707),
  mais il avait sept semaines, ne fonctionne pas avec league v2, et sa protection SSRF ne résout pas
  le nom d'hôte.
- **Un fournisseur d'identité externe** derrière le proxy OAuth du SDK : une infrastructure de plus,
  et le proxy a disparu de `mcp/sdk` 0.9.
- **Un JWT sans état pour la connexion MCP** : une requête SQL de moins par appel, mais plus de
  révocation immédiate.
- **`/mcp` hors de `/api`** : l'URL conventionnelle, mais une règle d'Ingress par environnement, une
  entrée `NON_API_PATHS` avec son propre firewall et son `access_control`, et le sidecar à adapter.
- **Les métadonnées OAuth sous `/api` seul**, trouvées par le pointeur `resource_metadata` et un émetteur
  à chemin, sans toucher à l'Ingress (2026-10-22) : suffit quand un refus précède la connexion, mais un
  `claude mcp login` à froid part de la racine et échoue. Un document OIDC à l'émetteur, que Claude Code
  essaie aussi, exige `jwks_uri` et les champs des jetons d'identité d'un fournisseur qui n'en émet pas.
- **Une seule forme de refus pour l'autorisation différée** (2026-10-22) : le 401 seul laisse ChatGPT
  sans écran de liaison selon sa documentation ; l'erreur d'outil seule ne déclenche rien chez Claude.
  **Un critère non déclaratif** pour les départager (mTLS d'OpenAI, plages d'IP) : une terminaison TLS
  ou des listes à tenir pour un choix qui ne décide d'aucun accès.
- **La seule révision sans session du protocole (2026-07-28)** : rien à stocker, mais les clients qui
  ne la parlent pas encore seraient refusés.
- **Le PDF du CV en ressource binaire** : un second format à garder synchrone avec le corpus, et un
  canal de plus pour un document qu'un modèle lit moins bien que le texte.
- **Un e-mail à l'auteur à chaque connexion MCP** : de la réactivité en cas d'abus, au prix du bruit ;
  le journal d'audit suffit en V1.
