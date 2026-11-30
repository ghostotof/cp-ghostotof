<?php

declare(strict_types=1);

namespace App\Tests\Shared\Infrastructure\Kubernetes;

use App\Tests\Support\KubernetesManifests;
use App\Tests\Support\PreprodBasicAuthEscapes;
use PHPUnit\Framework\AssertionFailedError;
use PHPUnit\Framework\Attributes\DataProvider;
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
     * Champs d'un Ingress qui sont des listes (un tableau vide n'est une liste que sous l'un d'eux).
     * La liste suit le schéma d'un Ingress (networking.k8s.io/v1) : `spec.rules`, `spec.tls`,
     * `tls[].hosts`, `http.paths`. Un autre champ vide n'est jamais deviné : le rejeu échoue (relecture).
     */
    private const array LIST_FIELDS = ['rules', 'tls', 'hosts', 'paths'];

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

    /**
     * Les chemins que le serveur appelle sans navigateur : ceux de l'objet
     * `cp-ghostotof-mcp-oauth` de la table partagée.
     *
     * @return list<string>
     */
    private function machinePaths(): array
    {
        $paths = array_map(strval(...), array_keys(PreprodBasicAuthEscapes::ROUTES[self::INGRESS]));
        sort($paths);

        return $paths;
    }

    /** @var list<string> */
    private array $directories = [];

    protected function tearDown(): void
    {
        foreach ($this->directories as $directory) {
            foreach ($this->globbed($directory.'/*/*') as $file) {
                unlink($file);
            }
            foreach ($this->globbed($directory.'/*') as $folder) {
                rmdir($folder);
            }
            rmdir($directory);
        }
        $this->directories = [];
        parent::tearDown();
    }

    /**
     * @return list<string>
     */
    private function globbed(string $pattern): array
    {
        $found = glob($pattern);

        return false === $found ? [] : $found;
    }

    /**
     * Une base et un overlay fabriqués dans un répertoire temporaire : de quoi
     * éprouver la lecture elle-même par une mutation.
     *
     * @param array<string, string> $baseFiles manifestes de la base, par nom
     *
     * @return array{KubernetesManifests, KubernetesManifests}
     */
    private function tree(array $baseFiles, string $overlayKustomization): array
    {
        $root = sys_get_temp_dir().'/preprod-scope-'.bin2hex(random_bytes(6));
        $this->directories[] = $root;
        mkdir($root.'/base', 0o700, true);
        mkdir($root.'/overlay', 0o700);
        foreach ($baseFiles as $file => $content) {
            file_put_contents($root.'/base/'.$file, $content);
        }
        file_put_contents($root.'/base/kustomization.yaml', $this->dump(['apiVersion' => 'kustomize.config.k8s.io/v1beta1', 'kind' => 'Kustomization', 'resources' => array_keys($baseFiles)]));
        file_put_contents($root.'/overlay/kustomization.yaml', $overlayKustomization);

        return [KubernetesManifests::in($root.'/base'), KubernetesManifests::in($root.'/overlay')];
    }

    /**
     * @param list<array<string, mixed>> $patches
     */
    private function overlayKustomization(array $patches): string
    {
        return $this->dump(['apiVersion' => 'kustomize.config.k8s.io/v1beta1', 'kind' => 'Kustomization', 'resources' => ['../../base'], 'patches' => $patches]);
    }

    /**
     * @param list<array<string, mixed>> $operations
     *
     * @return array<string, mixed>
     */
    private function patch(string $name, array $operations, string $kind = 'Ingress'): array
    {
        return ['target' => ['kind' => $kind, 'name' => $name], 'patch' => $this->dump($operations)];
    }

    /**
     * Un Ingress conforme : toute mutation de test part de lui.
     *
     * @return array<string, mixed>
     */
    private function validIngress(string $name): array
    {
        return [
            'apiVersion' => 'networking.k8s.io/v1',
            'kind' => 'Ingress',
            'metadata' => ['name' => $name, 'annotations' => ['a' => 'b']],
            'spec' => ['ingressClassName' => 'nginx', 'rules' => [['host' => self::PREPROD_HOST, 'http' => ['paths' => []]]]],
        ];
    }

    /**
     * @param array<mixed> $data
     */
    private function dump(array $data): string
    {
        return Yaml::dump($data, 10, 2);
    }

    /** Le rappel doit faire échouer le test : une lecture qui l'accepterait est le défaut éprouvé. */
    private function expectFailure(callable $read, string $message, ?string $failureContains = null): void
    {
        try {
            $read();
        } catch (AssertionFailedError $failure) {
            // Un échec pour une autre raison ne prouve pas la garde visée.
            if (null !== $failureContains) {
                self::assertStringContainsString($failureContains, $failure->getMessage(), $message);
            }

            return;
        }
        self::fail($message);
    }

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
        $expected = array_map(strval(...), array_keys(PreprodBasicAuthEscapes::ROUTES));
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

        self::assertSame($this->machinePaths(), $routed);
    }

    public function testTheRouterServesEachMachinePath(): void
    {
        self::bootKernel();
        $served = [];
        foreach (self::getContainer()->get('router')->getRouteCollection() as $route) {
            $served[$route->getPath()] = true;
        }

        foreach ($this->machinePaths() as $path) {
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
                    self::assertContains($value, PreprodBasicAuthEscapes::paths(), $where.' : chemin absent de la liste d\'autorisation fermée des objets hors Basic Auth.');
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
        $this->assertKnownPatches(KubernetesManifests::overlay('preprod'));
    }

    private function assertKnownPatches(KubernetesManifests $manifests): void
    {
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
            if ('Ingress' !== $kind) {
                // Une autre graphie (`ingress`) ne serait ni vérifiée ni appliquée ici : refusée.
                self::assertNotSame(0, strcasecmp('Ingress', $kind), $where.' : `target.kind` s\'écrit exactement `Ingress`.');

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
        foreach (PreprodBasicAuthEscapes::ROUTES as $name => $expected) {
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

    public function testAnIngressInsideAListIsRefused(): void
    {
        foreach (['List', 'IngressList'] as $kind) {
            [$base, $overlay] = $this->tree(
                ['ingress.yaml' => $this->dump($this->validIngress('cp-ghostotof'))."---\n".$this->dump(['apiVersion' => 'v1', 'kind' => $kind, 'items' => [$this->validIngress('hidden')]])],
                $this->overlayKustomization([]),
            );

            $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), $kind.' : kustomize aplatit les listes, un Ingress caché dedans doit faire échouer le test.');
        }
    }

    public function testEveryRenderedIngressIsPinnedToTheNginxClassAndThePreprodHost(): void
    {
        $mutations = [
            'classe absente' => static function (array $ingress): array {
                unset($ingress['spec']['ingressClassName']);

                return $ingress;
            },
            'autre classe' => static function (array $ingress): array {
                $ingress['spec']['ingressClassName'] = 'traefik';

                return $ingress;
            },
            'autre hôte' => static function (array $ingress): array {
                $ingress['spec']['rules'][0]['host'] = 'autre.example.com';

                return $ingress;
            },
            'règle sans hôte' => static function (array $ingress): array {
                unset($ingress['spec']['rules'][0]['host']);

                return $ingress;
            },
            'defaultBackend' => static function (array $ingress): array {
                $ingress['spec']['defaultBackend'] = ['service' => ['name' => 'backend', 'port' => ['number' => 80]]];

                return $ingress;
            },
        ];
        foreach ($mutations as $label => $mutate) {
            [$base, $overlay] = $this->tree(['ingress.yaml' => $this->dump($mutate($this->validIngress('cp-ghostotof')))], $this->overlayKustomization([]));

            $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), $label.' : un Ingress rendu doit être épinglé à nginx et à l\'hôte de la préprod.');
        }
    }

    public function testAnAddOnAnArrayIndexInsertsInsteadOfReplacing(): void
    {
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $this->dump($this->validIngress('cp-ghostotof'))],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => 'add', 'path' => '/spec/rules/0', 'value' => ['host' => self::PREPROD_HOST]], ['op' => 'add', 'path' => '/spec/rules/-', 'value' => ['host' => self::PREPROD_HOST, 'http' => ['paths' => []]]]])]),
        );

        $rules = $this->renderedIngresses($base, $overlay)['cp-ghostotof']['spec']['rules'];

        self::assertCount(3, $rules, '`add` sur un index insère (RFC 6902), `-` ajoute en fin.');
        self::assertArrayNotHasKey('http', $rules[0], 'La règle insérée est en tête.');
        self::assertArrayHasKey('http', $rules[1], 'La règle d\'origine est décalée, non remplacée.');
    }

    public function testAnAddOnAnIndexWithALeadingZeroFails(): void
    {
        // RFC 6901 : `01` n'est pas un index (kustomize le refuse aussi).
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $this->dump($this->validIngress('cp-ghostotof'))],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => 'add', 'path' => '/spec/rules/01', 'value' => ['host' => self::PREPROD_HOST]]])]),
        );

        $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), 'Un index à zéro initial est refusé (RFC 6901).');
    }

    /**
     * @return iterable<string, array{string}>
     */
    public static function numericOrDashStepsUnderAnEmptyNonListField(): iterable
    {
        yield 'index numérique' => ['1'];
        yield 'tiret' => ['-'];
    }

    #[DataProvider('numericOrDashStepsUnderAnEmptyNonListField')]
    public function testANumericOrDashStepUnderAnEmptyNonListFieldFails(string $step): void
    {
        // `annotations: {}` se lit `[]` en PHP : un pas numérique ou `-` dessous serait deviné table ou liste.
        // Le rejeu ne devine plus : il échoue et demande une relecture du patch.
        $ingress = $this->validIngress('cp-ghostotof');
        $ingress['metadata']['annotations'] = [];
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $this->dump($ingress)],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => 'add', 'path' => '/metadata/annotations/'.$step, 'value' => 'x']])]),
        );

        $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), 'Un pas « '.$step.' » sous un champ vide hors liste fermée ne se devine pas.', 'relecture');
    }

    #[DataProvider('numericOrDashStepsUnderAnEmptyNonListField')]
    public function testANumericOrDashStepUnderANonEmptyIntegerKeyedTableFails(string $step): void
    {
        // `annotations: {"0": a}` se lit `[0 => 'a']` en PHP, que `array_is_list` prend pour une liste.
        // `annotations` n'est pas dans LIST_FIELDS : c'est une table, et un index ou `-` dessous est refusé (S5-13).
        // Le YAML est écrit à la main : `Yaml::dump([0 => 'a'])` écrirait une séquence `- a`, pas une table.
        $yaml = $this->dump($this->validIngress('cp-ghostotof'));
        self::assertSame(1, substr_count($yaml, "  annotations:\n    a: b\n"), 'Annotations du manifeste de départ introuvables.');
        $yaml = str_replace("  annotations:\n    a: b\n", "  annotations: {\"0\": a}\n", $yaml);
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $yaml],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => 'add', 'path' => '/metadata/annotations/'.$step, 'value' => 'x']])]),
        );

        $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), 'Un pas « '.$step.' » sous une table non vide aux clés entières ne se traite pas en liste.', 'liste ou table, impossible à décider sans deviner');
    }

    #[DataProvider('numericOrDashStepsUnderAnEmptyNonListField')]
    public function testANumericOrDashStepUnderAListFieldHoldingATableFails(string $step): void
    {
        // `paths` est un champ de LIST_FIELDS, mais le manifeste y écrit une table : son nom dit
        // liste, sa forme dit table. `array_splice` y insérerait une clé `0` à côté de `a` sans
        // rien dire (S6-H) : le rejeu refuse plutôt que de deviner.
        $yaml = $this->dump($this->validIngress('cp-ghostotof'));
        self::assertSame(1, substr_count($yaml, "paths: {}\n"), 'Chemins du manifeste de départ introuvables.');
        $yaml = str_replace("paths: {}\n", "paths: {a: b}\n", $yaml);
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $yaml],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => 'add', 'path' => '/spec/rules/0/http/paths/'.$step, 'value' => 'x']])]),
        );

        $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), 'Un pas « '.$step.' » sous un champ liste qui tient une table ne s\'y insère pas.', 'tient une table');
    }

    /**
     * @return iterable<string, array{string}>
     */
    public static function operationsOnAKeyStepUnderANonListFieldHoldingAList(): iterable
    {
        yield 'add' => ['add'];
        yield 'replace' => ['replace'];
    }

    #[DataProvider('operationsOnAKeyStepUnderANonListFieldHoldingAList')]
    public function testAKeyStepUnderANonListFieldHoldingAListFails(string $op): void
    {
        // `annotations` n'est pas dans LIST_FIELDS : son nom dit table. Le manifeste y écrit pourtant
        // une liste (`annotations: [a]`) : `$cursor['foo'] = …` y poserait une clé texte à côté de
        // l'index 0 sans rien dire, un tableau mixte que ni kustomize ni YAML ne produisent (S6-I).
        // Le rejeu refuse, comme il refuse déjà une table sous un champ liste (S6-H).
        $yaml = $this->dump($this->validIngress('cp-ghostotof'));
        self::assertSame(1, substr_count($yaml, "  annotations:\n    a: b\n"), 'Annotations du manifeste de départ introuvables.');
        $yaml = str_replace("  annotations:\n    a: b\n", "  annotations: [a]\n", $yaml);
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $yaml],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => $op, 'path' => '/metadata/annotations/foo', 'value' => 'x']])]),
        );

        $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), 'Un pas « foo » ('.$op.') sous un champ table qui tient une liste ne s\'y écrit pas.', 'tient une liste');
    }

    public function testANonNumericStepUnderAnEmptyListFieldFails(): void
    {
        // `rules: []` est une liste (champ de LIST_FIELDS) : une clé de table dessous est une erreur, non une table devinée.
        $ingress = $this->validIngress('cp-ghostotof');
        $ingress['spec']['rules'] = [];
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $this->dump($ingress)],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => 'add', 'path' => '/spec/rules/host', 'value' => self::PREPROD_HOST]])]),
        );

        $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), 'Un pas non numérique sous un champ liste vide ne se devine pas.', 'relecture');
    }

    public function testAPatchOnAMissingParentFails(): void
    {
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $this->dump($this->validIngress('cp-ghostotof'))],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => 'add', 'path' => '/spec/tls/0/hosts', 'value' => [self::PREPROD_HOST]]])]),
        );

        $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), 'Un parent absent ne se crée pas (RFC 6902).');
    }

    public function testAReplaceOnAMissingTargetFails(): void
    {
        [$base, $overlay] = $this->tree(
            ['ingress.yaml' => $this->dump($this->validIngress('cp-ghostotof'))],
            $this->overlayKustomization([$this->patch('cp-ghostotof', [['op' => 'replace', 'path' => '/spec/rules/3/host', 'value' => self::PREPROD_HOST]])]),
        );

        $this->expectFailure(fn (): array => $this->renderedIngresses($base, $overlay), '`replace` exige une cible existante (RFC 6902).');
    }

    public function testAPatchTargetKindIsComparedStrictlyEverywhere(): void
    {
        // Les deux patchs attendus sont présents et justes : seul le patch en `kind: ingress` peut faire échouer.
        $kustomization = $this->overlayKustomization([
            $this->patch('cp-ghostotof', self::INGRESS_PATCHES['cp-ghostotof']),
            $this->patch('cp-ghostotof-oauth-metadata', self::INGRESS_PATCHES['cp-ghostotof-oauth-metadata']),
            $this->patch('autre', [['op' => 'replace', 'path' => '/spec/rules/0/host', 'value' => 'x.example']], 'ingress'),
        ]);
        [, $overlay] = $this->tree([], $kustomization);

        $this->expectFailure(fn () => $this->assertKnownPatches($overlay), 'Un `kind: ingress` ne se lit pas comme `Ingress` : ni vérifié, ni appliqué.', 's\'écrit exactement `Ingress`');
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
    private function renderedIngresses(?KubernetesManifests $base = null, ?KubernetesManifests $overlay = null): array
    {
        $base ??= KubernetesManifests::base();
        $overlay ??= KubernetesManifests::overlay('preprod');
        $found = [];
        $sources = [
            [$base, $base->resource('kustomization.yaml', 'Kustomization')],
            [$overlay, $overlay->resource('kustomization.yaml', 'Kustomization')],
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
                    $kind = $document['kind'] ?? null;
                    // kustomize aplatit `kind: List` et `*List` : un Ingress y échapperait à ce test.
                    self::assertFalse(\is_string($kind) && str_ends_with($kind, 'List'), $file.' : un document `kind: '.(\is_string($kind) ? $kind : '').'` peut contenir un Ingress que ce test ne lirait pas : l\'aplatir en documents.');
                    if ('Ingress' === $kind) {
                        $name = KubernetesManifests::text($document['metadata']['name'] ?? null);
                        $rendered = $this->withThePreprodPatches($name, $document, $overlay);
                        $this->assertPinned($name, $rendered);
                        $found[$name] = $rendered;
                    }
                }
            }
        }
        self::assertNotSame([], $found, 'Aucun Ingress lu : le test ne verrait rien.');

        return $found;
    }

    /**
     * Tout Ingress rendu, le principal compris, vise la classe `nginx` et
     * l'hôte de la préprod, sur chaque règle, sans `defaultBackend` : une autre
     * classe échapperait aux annotations lues ici, une règle sans hôte vaut
     * joker, un `defaultBackend` capterait tout l'hôte.
     *
     * @param array<mixed> $ingress
     */
    private function assertPinned(string $name, array $ingress): void
    {
        $spec = $this->table($ingress['spec'] ?? null, $name.' : spec.');
        self::assertSame('nginx', $spec['ingressClassName'] ?? null, $name.' : ingressClassName `nginx` exigé.');
        self::assertArrayNotHasKey('defaultBackend', $spec, $name.' : pas de defaultBackend, il capterait tout l\'hôte.');
        $rules = KubernetesManifests::entries($spec, 'rules');
        self::assertNotSame([], $rules, $name.' : au moins une règle.');
        foreach ($rules as $index => $rule) {
            self::assertSame(self::PREPROD_HOST, $rule['host'] ?? null, \sprintf('%s : règle %d : hôte de la préprod exigé (une règle sans hôte vaut joker).', $name, $index));
        }
    }

    /**
     * Le patch inline de l'overlay qui vise cet Ingress : la SEULE comparaison
     * de cible, partagée par la lecture des annotations et l'application des
     * opérations (`kind` strict : `ingress` n'est ni vérifié ni appliqué).
     */
    private function targetsIngress(mixed $patch, string $name): bool
    {
        $target = \is_array($patch) ? ($patch['target'] ?? null) : null;

        return \is_array($target) && 'Ingress' === ($target['kind'] ?? null) && $name === ($target['name'] ?? null);
    }

    /**
     * L'Ingress tel que les patchs JSON6902 inline de l'overlay le laissent
     * (`add` et `replace` seuls : la liste fermée du test des patchs refuse le reste).
     *
     * @param array<mixed> $ingress
     *
     * @return array<mixed>
     */
    private function withThePreprodPatches(string $name, array $ingress, KubernetesManifests $overlay): array
    {
        $kustomization = $overlay->resource('kustomization.yaml', 'Kustomization');
        foreach (KubernetesManifests::entries($kustomization, 'patches') as $patch) {
            if (!$this->targetsIngress($patch, $name)) {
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
        $path = KubernetesManifests::text($operation['path'] ?? null);
        self::assertStringStartsWith('/', $path, 'Pointeur JSON « '.$path.' » illisible.');
        $segments = array_map(static fn (string $segment): string => str_replace(['~1', '~0'], ['/', '~'], $segment), explode('/', substr($path, 1)));
        $last = array_pop($segments);
        // Nom du champ parent : seul un champ liste connu fait d'un tableau vide une liste.
        $parentField = [] === $segments ? '' : array_last($segments);
        self::assertArrayHasKey('value', $operation, $path.' : valeur absente.');
        $cursor = &$document;
        foreach ($segments as $segment) {
            // RFC 6902 : le parent doit exister, rien ne se crée en chemin.
            self::assertTrue(\array_key_exists($segment, $cursor) && \is_array($cursor[$segment]), $path.' : parent « '.$segment.' » absent.');
            $cursor = &$cursor[$segment];
        }
        // `{}` et `[]` sont le même tableau PHP, et `{"0": "a"}` est `array_is_list` : la forme du
        // tableau ne dit jamais liste ou table. Seul le NOM du champ décide : un champ de LIST_FIELDS
        // est une liste et n'accepte qu'un index ou `-` ; tout autre champ est une table et n'accepte
        // ni index numérique ni `-` (ambigus), qu'il soit vide ou non. Sinon : relecture du patch.
        // La forme ne sert qu'à refuser : un champ liste qui tient une table non vide échoue aussi.
        $numericOrDash = '-' === $last || 1 === preg_match('/^[0-9]+$/', $last);
        $isList = \in_array($parentField, self::LIST_FIELDS, true);
        self::assertTrue($isList === $numericOrDash, $path.' : pas « '.$last.' » sous le champ « '.$parentField.' » : liste ou table, impossible à décider sans deviner ; relecture du patch requise.');
        if ($isList) {
            // Le nom dit liste, mais le manifeste peut y écrire une table (`paths: {a: b}`) :
            // `array_splice` y glisserait une clé `0` sans rien dire. Échec fermé (S6-H).
            self::assertTrue(array_is_list($cursor), $path.' : le champ liste « '.$parentField.' » tient une table ; relecture du patch requise.');
            // RFC 6901 : un index n'a pas de zéro initial (`01` est refusé, comme par kustomize).
            $validIndex = 1 === preg_match('/^(0|[1-9][0-9]*)$/', $last);
            self::assertTrue('-' === $last || ($validIndex && (int) $last <= \count($cursor)), $path.' : index « '.$last.' » invalide ou hors de la liste.');
            $index = '-' === $last ? \count($cursor) : (int) $last;
            if ('add' === $op) {
                array_splice($cursor, $index, 0, [$operation['value']]);
            } else {
                self::assertTrue($index < \count($cursor), $path.' : `replace` exige une cible existante.');
                $cursor[$index] = $operation['value'];
            }
        } else {
            // Symétrique du refus ci-dessus : le nom dit table, mais le manifeste peut y écrire une
            // liste (`annotations: [a]`). `$cursor['foo'] = …` y poserait une clé texte à côté de
            // l'index 0, un tableau mixte que ni YAML ni kustomize ne produisent. Échec fermé, pour
            // `add` comme pour `replace` (le second échouait déjà, mais sur « cible existante »).
            // Une table vide (`{}`, lue `[]`) passe. Faux positif accepté, échec fermé : une table
            // non vide aux seules clés entières (`{"0": a}`, `array_is_list`) est refusée aussi.
            // Limite acceptée : une liste vide (`annotations: []`) est lue `[]`, comme une table
            // vide, et passe. Aucun chemin ne s'ouvre pour autant : kustomize échoue bruyamment sur
            // un `add` d'une clé texte dans une liste, le rendu n'est jamais produit. Une clé entière
            // (`/metadata/annotations/0`), elle, y est ajoutée et le rendu tient une liste : l'API la
            // refuse (`annotations` est une `map[string]string`), l'application échoue sans rien ouvrir.
            self::assertTrue([] === $cursor || !array_is_list($cursor), $path.' : le champ table « '.$parentField.' » tient une liste ; relecture du patch requise.');
            if ('add' === $op) {
                $cursor[$last] = $operation['value'];
            } else {
                self::assertArrayHasKey($last, $cursor, $path.' : `replace` exige une cible existante.');
                $cursor[$last] = $operation['value'];
            }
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
            if (!$this->targetsIngress($patch, $name)) {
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
