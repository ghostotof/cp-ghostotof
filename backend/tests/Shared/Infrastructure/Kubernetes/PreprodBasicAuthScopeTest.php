<?php

declare(strict_types=1);

namespace App\Tests\Shared\Infrastructure\Kubernetes;

use App\Tests\Support\KubernetesManifests;
use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;
use Symfony\Component\Yaml\Yaml;

/**
 * Ce que la Basic Auth de la préprod couvre, et ce qui lui échappe (#653).
 *
 * ingress-nginx applique les annotations `auth-*` à tous les chemins d'un même
 * objet Ingress : pour laisser un chemin sans Basic Auth, il faut un objet à
 * part. La liste des objets qui y échappent est donc FERMÉE ici : un futur
 * objet sans annotation, ajouté pour un autre besoin, ouvrirait des chemins
 * sans que personne le voie, et ce test rougit.
 *
 * Les chemins « machine » (`/api/mcp`, `/api/oauth/token`, `/api/oauth/revoke`)
 * sont appelés par un serveur, qui ne sait pas répondre à un défi Basic ; en
 * `Exact`, ils ne capturent aucun chemin voisin. L'autorisation et le
 * consentement s'ouvrent dans le navigateur de la personne, qui répond au
 * défi : ils restent derrière la Basic Auth (décision D-A du plan de #653).
 *
 * Les manifestes sont lus fichier par fichier ({@see KubernetesManifests}),
 * jamais rendus par kustomize, absent du conteneur de dev.
 */
final class PreprodBasicAuthScopeTest extends KernelTestCase
{
    private const string MANIFEST = 'ingress-mcp-oauth.yaml';

    private const string INGRESS = 'cp-ghostotof-mcp-oauth';

    private const string MAIN_INGRESS = 'cp-ghostotof';

    private const string PREPROD_HOST = 'preprod.cp-ghostotof.com';

    private const string AUTH_ANNOTATION = 'nginx.ingress.kubernetes.io/auth-type';

    /** Liste fermée des objets Ingress de la préprod qui échappent à la Basic Auth. */
    private const array ESCAPING = ['cp-ghostotof-healthz', 'cp-ghostotof-oauth-metadata', self::INGRESS];

    /**
     * Liste d'autorisation FERMÉE de tous les chemins que les objets hors Basic
     * Auth peuvent porter (healthz, métadonnées OAuth, chemins machine). Un
     * chemin de plus doit être ajouté ici, donc relu, avec sa raison.
     */
    private const array ESCAPING_PATHS = [
        '/healthz',
        '/.well-known/oauth-protected-resource/api/mcp',
        '/.well-known/oauth-authorization-server/api/oauth',
        '/api/mcp',
        '/api/oauth/revoke',
        '/api/oauth/token',
    ];

    /**
     * Table FERMÉE des routes de chaque objet hors Basic Auth : chemin =>
     * `service:port`, telle que l'hôte de la préprod les sert une fois les
     * patchs de l'overlay appliqués. Un chemin ou un backend de plus se lit ici.
     */
    private const array ESCAPING_ROUTES = [
        'cp-ghostotof-healthz' => [
            '/healthz' => 'frontend:80',
        ],
        'cp-ghostotof-oauth-metadata' => [
            '/.well-known/oauth-protected-resource/api/mcp' => 'backend:80',
            '/.well-known/oauth-authorization-server/api/oauth' => 'backend:80',
        ],
        self::INGRESS => [
            '/api/mcp' => 'backend:80',
            '/api/oauth/revoke' => 'backend:80',
            '/api/oauth/token' => 'backend:80',
        ],
    ];

    /**
     * Les annotations EXACTES de l'Ingress principal, patchs de l'overlay
     * appliqués : `satisfy`, `whitelist-source-range`, `configuration-snippet`,
     * `auth-secret-type`… qui en défont ou en contournent la Basic Auth y sont
     * refusés par construction.
     */
    private const array MAIN_ANNOTATIONS = [
        'cert-manager.io/cluster-issuer' => 'letsencrypt',
        'nginx.ingress.kubernetes.io/auth-realm' => 'Preprod - acces restreint',
        'nginx.ingress.kubernetes.io/auth-secret' => 'preprod-basic-auth',
        'nginx.ingress.kubernetes.io/auth-type' => 'basic',
    ];

    /**
     * Les SEULS patchs de l'overlay qui visent un Ingress, par nom : liste
     * fermée d'opérations exactes. Toute autre forme (autre opération, autre
     * cible, sélecteur, fichier) est refusée : relire alors l'objet visé.
     */
    private const array INGRESS_PATCHES = [
        'cp-ghostotof' => [
            ['op' => 'replace', 'path' => '/spec/rules/0/host', 'value' => 'preprod.cp-ghostotof.com'],
            ['op' => 'replace', 'path' => '/spec/tls/0/hosts', 'value' => ['preprod.cp-ghostotof.com']],
            ['op' => 'replace', 'path' => '/spec/tls/0/secretName', 'value' => 'cp-ghostotof-preprod-tls'],
            ['op' => 'add', 'path' => '/metadata/annotations/nginx.ingress.kubernetes.io~1auth-type', 'value' => 'basic'],
            ['op' => 'add', 'path' => '/metadata/annotations/nginx.ingress.kubernetes.io~1auth-secret', 'value' => 'preprod-basic-auth'],
            ['op' => 'add', 'path' => '/metadata/annotations/nginx.ingress.kubernetes.io~1auth-realm', 'value' => 'Preprod - acces restreint'],
        ],
        'cp-ghostotof-oauth-metadata' => [
            ['op' => 'replace', 'path' => '/spec/rules/0/host', 'value' => 'preprod.cp-ghostotof.com'],
        ],
    ];

    /** Patchs par fichier admis (sans cible) : leurs documents ne doivent contenir aucun Ingress. */
    private const array PATCH_FILES = ['backend-xdebug.yaml'];

    /** Champs de premier niveau admis, par kustomization : tout autre champ peut réécrire un Ingress. */
    private const array KUSTOMIZATION_FIELDS = [
        'overlay' => ['apiVersion', 'kind', 'namespace', 'resources', 'configMapGenerator', 'images', 'replicas', 'patches'],
        'base' => ['apiVersion', 'kind', 'labels', 'resources', 'configMapGenerator', 'images'],
    ];

    /** Préfixes qu'aucun objet hors Basic Auth ne peut porter (`/` seul est refusé en exact). */
    private const array FORBIDDEN_PREFIXES = ['/api/me', '/api/backoffice', '/api/oauth/authorize', '/api/oauth/consent', '/api/login', '/fr', '/en'];

    /** Les chemins que le serveur appelle sans navigateur. */
    private const array MACHINE_PATHS = ['/api/mcp', '/api/oauth/revoke', '/api/oauth/token'];

    public function testTheMainIngressKeepsTheBasicAuth(): void
    {
        $annotations = $this->annotationsAddedByThePreprodOverlay(self::MAIN_INGRESS);

        self::assertSame('basic', $annotations['nginx.ingress.kubernetes.io/auth-type'] ?? null);
        self::assertSame('preprod-basic-auth', $annotations['nginx.ingress.kubernetes.io/auth-secret'] ?? null);
        self::assertArrayHasKey('nginx.ingress.kubernetes.io/auth-realm', $annotations);
    }

    public function testOnlyTheListedIngressObjectsEscapeTheBasicAuth(): void
    {
        $escaping = [];
        foreach ($this->renderedIngresses() as $name => $ingress) {
            if (!$this->isBehindTheBasicAuth($name, $ingress)) {
                $escaping[] = $name;
            }
        }
        sort($escaping);
        $expected = self::ESCAPING;
        sort($expected);

        self::assertSame($expected, $escaping, 'Un objet Ingress de préprod sans Basic Auth doit être listé ici, avec sa raison.');
    }

    public function testTheMcpOauthIngressRoutesExactlyTheMachinePaths(): void
    {
        $ingress = $this->ingress();
        self::assertSame(self::INGRESS, $ingress['metadata']['name'] ?? null);
        self::assertSame('nginx', $ingress['spec']['ingressClassName'] ?? null);

        $rules = KubernetesManifests::entries($ingress['spec'] ?? [], 'rules');
        self::assertCount(1, $rules, 'Une seule règle : l\'hôte de la préprod.');
        self::assertSame(self::PREPROD_HOST, $rules[0]['host'] ?? null);

        $routed = [];
        foreach (KubernetesManifests::entries($rules[0]['http'] ?? [], 'paths') as $path) {
            self::assertSame('Exact', $path['pathType'] ?? null, KubernetesManifests::text($path['path'] ?? null).' : pathType Exact attendu.');
            self::assertSame(['service' => ['name' => 'backend', 'port' => ['number' => 80]]], $path['backend'] ?? null);
            $routed[] = $path['path'] ?? null;
        }
        sort($routed);

        self::assertSame(self::MACHINE_PATHS, $routed);
    }

    public function testTheRouterServesEachMachinePath(): void
    {
        self::bootKernel();
        $served = [];
        foreach (self::getContainer()->get('router')->getRouteCollection() as $route) {
            $served[$route->getPath()] = true;
        }

        foreach (self::MACHINE_PATHS as $path) {
            self::assertArrayHasKey($path, $served, 'Aucune route du routeur à '.$path.' : l\'Ingress enverrait au backend un chemin qu\'il ne sert pas.');
        }
    }

    public function testTheMcpOauthIngressCarriesNoAnnotationNorCertificate(): void
    {
        $ingress = $this->ingress();

        self::assertArrayNotHasKey('annotations', $ingress['metadata'] ?? [], self::INGRESS.' ne porte aucune annotation.');
        self::assertArrayNotHasKey('tls', $ingress['spec'] ?? []);
        self::assertSame([], $this->annotationsAddedByThePreprodOverlay(self::INGRESS), 'Aucun patch de l\'overlay ne pose d\'annotation sur '.self::INGRESS.'.');
    }

    public function testTheKustomizationListsIt(): void
    {
        $kustomization = KubernetesManifests::overlay('preprod')->resource('kustomization.yaml', 'Kustomization');

        self::assertContains(self::MANIFEST, $kustomization['resources'] ?? []);
    }

    public function testTheConsentTheAuthorizationAndTheAccountRoutesStayBehindTheBasicAuth(): void
    {
        $checked = 0;
        foreach ($this->renderedIngresses() as $name => $ingress) {
            if ($this->isBehindTheBasicAuth($name, $ingress)) {
                continue;
            }
            foreach (KubernetesManifests::entries($ingress['spec'] ?? [], 'rules') as $rule) {
                foreach (KubernetesManifests::entries($rule['http'] ?? [], 'paths') as $path) {
                    $value = KubernetesManifests::text($path['path'] ?? null);
                    $where = \sprintf('%s : %s', $name, $value);
                    ++$checked;
                    self::assertNotSame('Prefix', $path['pathType'] ?? null, $where.' : un Prefix hors Basic Auth ouvrirait tout ce qui le suit.');
                    self::assertNotSame('/', $value, $where.' doit rester derrière la Basic Auth.');
                    foreach (self::FORBIDDEN_PREFIXES as $prefix) {
                        self::assertFalse(str_starts_with($value, $prefix), $where.' : le préfixe '.$prefix.' doit rester derrière la Basic Auth.');
                    }
                    self::assertContains($value, self::ESCAPING_PATHS, $where.' : chemin absent de la liste d\'autorisation fermée des objets hors Basic Auth.');
                }
            }
        }
        self::assertGreaterThan(0, $checked, 'Aucun chemin hors Basic Auth lu : le test ne verrait rien.');
    }

    public function testTheKustomizationsDeclareOnlyKnownFields(): void
    {
        foreach (self::KUSTOMIZATION_FIELDS as $where => $allowed) {
            $manifests = 'base' === $where ? KubernetesManifests::base() : KubernetesManifests::overlay('preprod');
            $kustomization = $manifests->resource('kustomization.yaml', 'Kustomization');

            self::assertSame(
                [],
                array_values(array_diff(array_map(strval(...), array_keys($kustomization)), $allowed)),
                $where.' : champ de kustomization inconnu (`patchesStrategicMerge`, `patchesJson6902`, `components`, `replacements`, `commonAnnotations`… peuvent réécrire un Ingress sans que ce test le lise) : relire tous les Ingress.',
            );
        }
    }

    public function testThePatchesReachOnlyTheKnownIngressOperations(): void
    {
        $manifests = KubernetesManifests::overlay('preprod');
        $seen = [];
        foreach (KubernetesManifests::entries($manifests->resource('kustomization.yaml', 'Kustomization'), 'patches') as $index => $patch) {
            $where = \sprintf('patches[%d]', $index + 1);

            if (isset($patch['path'])) {
                $file = KubernetesManifests::text($patch['path']);
                self::assertSame(['path'], array_keys($patch), $where.' : un patch par fichier ne porte que `path`.');
                self::assertContains($file, self::PATCH_FILES, $where.' : patch par fichier '.$file.' inconnu : relire qu\'il ne touche aucun Ingress.');
                foreach ($manifests->documents($file) as $document) {
                    self::assertNotSame('Ingress', $document['kind'] ?? null, $where.' : '.$file.' vise un Ingress.');
                }

                continue;
            }

            $target = $this->table($patch['target'] ?? null, $where.' : un patch sans `path` porte une `target`.');
            $kind = $target['kind'] ?? null;
            self::assertTrue(\is_string($kind) && 1 === preg_match('/^[A-Za-z]+$/', $kind), $where.' : `target.kind` doit être un nom littéral (un motif ou l\'absence de `kind` peut viser un Ingress).');
            if (0 !== strcasecmp('Ingress', $kind)) {
                continue;
            }

            $name = KubernetesManifests::text($target['name'] ?? null);
            self::assertSame(['kind', 'name'], $this->keys($target), $where.' : une cible d\'Ingress n\'a que `kind` et `name` exact (ni `labelSelector`, ni `annotationSelector`, ni `group`).');
            self::assertSame(['patch', 'target'], $this->keys($patch), $where.' : un patch d\'Ingress n\'a que `target` et `patch`.');
            self::assertArrayHasKey($name, self::INGRESS_PATCHES, $where.' : patch sur l\'Ingress « '.$name.' » absent de la liste fermée.');
            self::assertArrayNotHasKey($name, $seen, $where.' : second patch sur « '.$name.' ».');
            $seen[$name] = true;
            self::assertSame(self::INGRESS_PATCHES[$name], Yaml::parse(KubernetesManifests::text($patch['patch'] ?? null)), $where.' : les opérations sur « '.$name.' » diffèrent de la liste fermée.');
        }

        self::assertSame(array_keys(self::INGRESS_PATCHES), array_keys($seen), 'Chaque patch de la liste fermée est attendu dans l\'overlay.');
    }

    public function testTheMainIngressCarriesExactlyTheExpectedAnnotations(): void
    {
        $annotations = $this->table($this->renderedIngresses()[self::MAIN_INGRESS]['metadata']['annotations'] ?? null, 'Annotations de l\'Ingress principal.');
        ksort($annotations);
        $expected = self::MAIN_ANNOTATIONS;
        ksort($expected);

        self::assertSame($expected, $annotations, 'Annotation en plus ou en moins sur l\'Ingress principal.');
    }

    public function testEachIngressOutsideTheBasicAuthIsClosedAndRoutesItsTable(): void
    {
        $ingresses = $this->renderedIngresses();
        foreach (self::ESCAPING_ROUTES as $name => $expected) {
            self::assertArrayHasKey($name, $ingresses, $name.' : objet attendu absent.');
            $ingress = $ingresses[$name];
            $metadata = $this->table($ingress['metadata'] ?? null, $name.' : metadata.');
            $spec = $this->table($ingress['spec'] ?? null, $name.' : spec.');

            // Une annotation (`server-snippet`…) agirait sur tout l'hôte, pas sur ses seuls chemins.
            self::assertArrayNotHasKey('annotations', $metadata, $name.' : aucune annotation hors Basic Auth.');
            self::assertArrayNotHasKey('tls', $spec, $name.' : pas de tls.');
            self::assertArrayNotHasKey('defaultBackend', $spec, $name.' : pas de defaultBackend, il capterait tout l\'hôte.');
            self::assertSame(['ingressClassName', 'rules'], $this->keys($spec), $name.' : spec fermée à `ingressClassName` et `rules`.');

            $routes = [];
            foreach (KubernetesManifests::entries($spec, 'rules') as $rule) {
                self::assertSame(['host', 'http'], $this->keys($rule), $name.' : une règle n\'a que `host` et `http`.');
                // Un hôte vide vaut joker : l'objet capterait ce chemin sur tout hôte.
                self::assertSame(self::PREPROD_HOST, $rule['host'], $name.' : hôte de la préprod exigé.');
                $http = $this->table($rule['http'], $name.' : http.');
                self::assertSame(['paths'], $this->keys($http), $name.' : http n\'a que `paths`.');
                foreach (KubernetesManifests::entries($http, 'paths') as $path) {
                    $value = KubernetesManifests::text($path['path'] ?? null);
                    self::assertSame(['backend', 'path', 'pathType'], $this->keys($path), $name.' : '.$value.' : clés de chemin inattendues.');
                    // `ImplementationSpecific` est un préfixe pour ingress-nginx.
                    self::assertSame('Exact', $path['pathType'], $name.' : '.$value.' : pathType Exact exigé.');
                    $service = $this->table($this->table($path['backend'], $name.' : backend.')['service'] ?? null, $name.' : service.');
                    self::assertSame(['name', 'port'], $this->keys($service), $name.' : '.$value.' : service = nom et port.');
                    $port = $this->table($service['port'], $name.' : port.');
                    self::assertSame(['number'], $this->keys($port), $name.' : '.$value.' : port par numéro.');
                    self::assertArrayNotHasKey($value, $routes, $name.' : '.$value.' : chemin en double.');
                    $routes[$value] = KubernetesManifests::text($service['name']).':'.(\is_int($port['number']) ? $port['number'] : 'invalide');
                }
            }
            ksort($routes);
            ksort($expected);

            self::assertSame($expected, $routes, $name.' : routes différentes de la table fermée.');
        }
    }

    /**
     * Un objet est protégé seulement si `auth-type` vaut exactement `basic` ET
     * qu'un `auth-secret` non vide est posé (sur l'objet ou par un patch de
     * l'overlay) : une annotation présente mais vide ou d'une autre valeur ne
     * protège rien.
     *
     * @param array<mixed> $ingress
     */
    private function isBehindTheBasicAuth(string $name, array $ingress): bool
    {
        $own = $ingress['metadata']['annotations'] ?? [];
        $annotations = array_merge(\is_array($own) ? $own : [], $this->annotationsAddedByThePreprodOverlay($name));
        $secret = $annotations['nginx.ingress.kubernetes.io/auth-secret'] ?? null;

        return 'basic' === ($annotations[self::AUTH_ANNOTATION] ?? null) && \is_string($secret) && '' !== trim($secret);
    }

    /**
     * @return array<mixed>
     */
    private function ingress(): array
    {
        return KubernetesManifests::overlay('preprod')->resource(self::MANIFEST, 'Ingress');
    }

    /**
     * Chaque Ingress de la préprod, par nom : ceux de la base et ceux que
     * l'overlay ajoute lui-même (les patchs se lisent à part).
     *
     * @return array<string, array<mixed>>
     */
    private function renderedIngresses(): array
    {
        $found = [];
        $sources = [
            [KubernetesManifests::base(), KubernetesManifests::base()->resource('kustomization.yaml', 'Kustomization')],
            [KubernetesManifests::overlay('preprod'), KubernetesManifests::overlay('preprod')->resource('kustomization.yaml', 'Kustomization')],
        ];
        foreach ($sources as [$manifests, $kustomization]) {
            foreach ($kustomization['resources'] ?? [] as $file) {
                $file = KubernetesManifests::text($file);
                // La base est lue par sa propre entrée de `$sources`.
                if ('../../base' === $file) {
                    continue;
                }
                // Une ressource qu'on ne lit pas pourrait porter un Ingress : refusée plutôt que sautée.
                self::assertSame(1, preg_match('/^[A-Za-z0-9._-]+\.yaml$/', $file), 'Ressource « '.$file.' » illisible par ce test (sous-dossier, sous-kustomization ou extension autre que .yaml) : la lire ici ou la refuser.');
                foreach ($manifests->documents($file) as $document) {
                    if ('Ingress' === ($document['kind'] ?? null)) {
                        $name = KubernetesManifests::text($document['metadata']['name'] ?? null);
                        $found[$name] = $this->withThePreprodPatches($name, $document);
                    }
                }
            }
        }
        self::assertNotSame([], $found, 'Aucun Ingress lu : le test ne verrait rien.');

        return $found;
    }

    /**
     * L'Ingress tel que les patchs JSON6902 inline de l'overlay le laissent
     * (`add` et `replace` seuls : la liste fermée du test des patchs refuse le reste).
     *
     * @param array<mixed> $ingress
     *
     * @return array<mixed>
     */
    private function withThePreprodPatches(string $name, array $ingress): array
    {
        $kustomization = KubernetesManifests::overlay('preprod')->resource('kustomization.yaml', 'Kustomization');
        foreach (KubernetesManifests::entries($kustomization, 'patches') as $patch) {
            $target = $patch['target'] ?? null;
            if (!\is_array($target) || 'Ingress' !== ($target['kind'] ?? null) || $name !== ($target['name'] ?? null)) {
                continue;
            }
            $operations = Yaml::parse(KubernetesManifests::text($patch['patch'] ?? null));
            foreach (\is_array($operations) ? $operations : [] as $operation) {
                self::assertIsArray($operation);
                $ingress = $this->apply($ingress, $operation);
            }
        }

        return $ingress;
    }

    /**
     * @param array<mixed> $document
     * @param array<mixed> $operation
     *
     * @return array<mixed>
     */
    private function apply(array $document, array $operation): array
    {
        $op = KubernetesManifests::text($operation['op'] ?? null);
        self::assertContains($op, ['add', 'replace'], 'Opération « '.$op.' » non lue par ce test.');
        $segments = array_map(static fn (string $segment): string => str_replace(['~1', '~0'], ['/', '~'], $segment), explode('/', substr(KubernetesManifests::text($operation['path'] ?? null), 1)));
        $last = array_pop($segments);
        $cursor = &$document;
        foreach ($segments as $segment) {
            if (!\is_array($cursor[$segment] ?? null)) {
                $cursor[$segment] = [];
            }
            $cursor = &$cursor[$segment];
        }
        if ('-' === $last) {
            $cursor[] = $operation['value'] ?? null;
        } else {
            $cursor[$last] = $operation['value'] ?? null;
        }

        return $document;
    }

    /**
     * @return array<mixed>
     */
    private function table(mixed $value, string $what): array
    {
        self::assertIsArray($value, $what);

        return $value;
    }

    /**
     * Les clés d'une table, triées, en chaînes.
     *
     * @param array<mixed> $table
     *
     * @return list<string>
     */
    private function keys(array $table): array
    {
        $keys = array_map(strval(...), array_keys($table));
        sort($keys);

        return $keys;
    }

    /**
     * Les annotations que les patchs de l'overlay de préprod posent sur
     * l'Ingress nommé, par clé (`~1` est le `/` d'un pointeur JSON).
     *
     * @return array<string, mixed>
     */
    private function annotationsAddedByThePreprodOverlay(string $name): array
    {
        $kustomization = KubernetesManifests::overlay('preprod')->resource('kustomization.yaml', 'Kustomization');
        $added = [];
        foreach (KubernetesManifests::entries($kustomization, 'patches') as $patch) {
            $target = $patch['target'] ?? null;
            if (!\is_array($target) || 'Ingress' !== ($target['kind'] ?? null) || $name !== ($target['name'] ?? null)) {
                continue;
            }
            $operations = Yaml::parse(KubernetesManifests::text($patch['patch'] ?? null));
            foreach (\is_array($operations) ? $operations : [] as $operation) {
                $path = KubernetesManifests::text($operation['path'] ?? null);
                if (str_starts_with($path, '/metadata/annotations/')) {
                    $added[str_replace('~1', '/', substr($path, \strlen('/metadata/annotations/')))] = $operation['value'] ?? null;
                }
            }
        }

        return $added;
    }
}
