# v0.30.3 — Correctifs de sécurité : PHP 8.5.13, PostgreSQL 18.7, Symfony 8.1.13, vue-i18n 11.4.26

Cette release est un correctif de sécurité. Elle monte les images figées (PHP, nginx, PostgreSQL, RabbitMQ,
Node), les composants Symfony en 8.1.13 et `vue-i18n` en 11.4.26, et remet à jour le lockfile npm. Une faille
critique de `cross-spawn` faisait échouer `npm audit --audit-level=high` dans la CI. Elle est coupée de `main`,
car `develop` porte la phase 2 du serveur MCP, qui n'est pas encore livrée.

## Ce qui change

- **Images figées** (`.env`, `versions.lock`, manifestes Kubernetes et service PostgreSQL de la CI, épinglés à
  l'identique) :
  - PHP 8.5.12 → **8.5.13** (FPM, CVE-2026-129289) ;
  - nginx 1.30.6 → **1.30.8**, PostgreSQL 18.6 → **18.7**, RabbitMQ 4.3.5 → **4.3.8**, Node 26.8.1 → **26.14.0**.
- **Symfony 8.1.13** : `cache`, `dependency-injection`, `http-client`, `http-foundation`, `http-kernel`,
  `property-access`, `security-core`, `serializer`, `string`, `validator`, `yaml` et quelques autres
  composants passent à leur dernière version 8.1.x. Les polyfills montent en 1.44.1. `composer.json` ne
  change pas : les contraintes restent en `8.1.*`.
- **vue-i18n 11.4.26** (avec `@intlify/shared` et `@intlify/core-base`) corrige GHSA-9qc3-h48f-7h96 (haute)
  et GHSA-786j-gfwp-vhm5 (modérée). Ces avis visent la sanitisation du HTML des traductions et le rendu côté
  serveur. L'exposition est nulle : le front n'a ni `v-html` ni SSR, et les messages sont versionnés.
- **Lockfile npm** : mis à jour dans les plages semver, ce qui corrige la faille critique de `cross-spawn`
  (7.0.6, tirée par ESLint). Autres montées : Vite 8.4.1, Vitest 5.1.2, `vue-router` 5.6.1, ESLint 10.16,
  `typescript-eslint` 8.75, `@vue/test-utils` 2.6.0, Bootstrap 5.3.9.
- **Risque accepté** : six vulnérabilités npm modérées restent ouvertes, dont GHSA-qxr8-q827-836c. Elles
  viennent de `minimatch` et `glob`, tirés par `@vue/test-utils` et `@intlify/eslint-plugin-vue-i18n`. Ce sont
  des outils de développement seulement, absents de l'image servie. `npm audit fix --force` ferait redescendre
  ces deux paquets.
- **Hors de cette release** : les montées majeures (TypeScript 7, jsdom 31, Symfony 8.2, `symfony/ai-*` et
  `symfony/mcp-bundle` 0.15) passeront par `develop`.

## À savoir pour le déploiement

- **Aucune migration**, aucun changement de clé ni de secret : pas de fenêtre de maintenance, et pas besoin de
  rejouer la procédure des rôles. PostgreSQL 18.7 ne change pas l'empreinte de schéma #611 : la suite backend
  passe sur une base migrée avec les migrations de cette version.
- **PostgreSQL et RabbitMQ redémarrent** (`Recreate`), car leur image change. L'API subit une **courte
  coupure** : les requêtes qui lisent la base échouent pendant le redémarrage de PostgreSQL, et
  `POST /api/contact` comme les invitations répondent `503` pendant celui de RabbitMQ. La montée 18.6 → 18.7 est
  mineure : le format des données ne change pas, et le volume persistant est relu tel quel.
- Les pods backend (php-fpm et le sidecar nginx), worker et frontend redémarrent, comme à chaque release.
- **Préprod** : ce déploiement remplace la 0.31.0 validée. Elle devra être redéployée et revalidée après cette
  release.

## Vérifications

- **Préprod et prod** : `/` et `/api/watch` répondent `200`, et le formulaire de contact passe comme avant.
- **Bases de données** : `kubectl -n <ns> rollout status deployment/postgres` et `deployment/rabbitmq` finissent
  au vert, et leurs journaux ne montrent aucune erreur au démarrage sur le volume existant.
- **E-mails** : le message du formulaire de contact arrive, ce qui prouve que le worker consomme toujours la
  file RabbitMQ.
