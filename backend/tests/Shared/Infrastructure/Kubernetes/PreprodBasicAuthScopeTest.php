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
                if (!str_ends_with($file, '.yaml') || str_contains($file, '/')) {
                    continue;
                }
                foreach ($manifests->documents($file) as $document) {
                    if ('Ingress' === ($document['kind'] ?? null)) {
                        $found[KubernetesManifests::text($document['metadata']['name'] ?? null)] = $document;
                    }
                }
            }
        }
        self::assertNotSame([], $found, 'Aucun Ingress lu : le test ne verrait rien.');

        return $found;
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
