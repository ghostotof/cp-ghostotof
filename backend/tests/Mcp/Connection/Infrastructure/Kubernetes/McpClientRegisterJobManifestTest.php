<?php

declare(strict_types=1);

namespace App\Tests\Mcp\Connection\Infrastructure\Kubernetes;

use App\Tests\Support\KubernetesManifests;
use PHPUnit\Framework\TestCase;

/**
 * #653 (D-D) : `k8s/base/mcp-client-register-job.yaml` lance
 * `app:mcp:client:register` dans son propre pod, jamais par `kubectl exec`.
 * Les paramètres du client (identifiant, nom, redirections) ne passent par
 * aucun argument de `kubectl` : ils sont lus dans une ConfigMap créée depuis
 * des fichiers, montée en lecture seule.
 *
 * Ce test pince ce qui fait de ce Job une voie sûre : hors kustomize, une
 * seule tentative, nettoyage automatique, même durcissement que les autres
 * Jobs du backend.
 */
final class McpClientRegisterJobManifestTest extends TestCase
{
    private const string MANIFEST = 'mcp-client-register-job.yaml';
    private const string CONFIG_MAP = 'mcp-client-register';
    private const string MOUNT = '/run/config/mcp-client-register';

    /** Hors de `kustomization.yaml` : un `apply -k` ne doit jamais enregistrer de client. */
    public function testItIsNotListedByAnyKustomization(): void
    {
        self::assertStringNotContainsString(self::MANIFEST, KubernetesManifests::base()->source('kustomization.yaml'));
    }

    public function testItRunsOnceAndCleansItself(): void
    {
        $spec = $this->job()['spec'] ?? null;
        self::assertIsArray($spec);
        self::assertSame(0, $spec['backoffLimit'] ?? null);
        // 360 s : au-dessus de l'attente de 300 s de la procédure (convention #535).
        self::assertSame(360, $spec['activeDeadlineSeconds'] ?? null);
        self::assertSame(86400, $spec['ttlSecondsAfterFinished'] ?? null);
    }

    public function testItCarriesNoServiceAccountToken(): void
    {
        $spec = $this->podSpec();
        self::assertFalse($spec['automountServiceAccountToken'] ?? null);
        self::assertSame('Never', $spec['restartPolicy'] ?? null);
    }

    public function testItRunsUnprivileged(): void
    {
        self::assertSame([
            'runAsNonRoot' => true,
            'runAsUser' => 10001,
            'readOnlyRootFilesystem' => true,
            'allowPrivilegeEscalation' => false,
            'capabilities' => ['drop' => ['ALL']],
        ], $this->container()['securityContext'] ?? null);
    }

    public function testItSeedsTheSystemCacheFirst(): void
    {
        $spec = $this->podSpec();
        $init = KubernetesManifests::firstWith($spec, 'initContainers', 'name', 'seed-cache-system');
        self::assertNotNull($init);

        $volume = KubernetesManifests::firstWith($spec, 'volumes', 'name', 'cache-system');
        self::assertNotNull($volume);
        self::assertArrayHasKey('emptyDir', $volume);

        $mount = KubernetesManifests::firstWith($this->container(), 'volumeMounts', 'name', 'cache-system');
        self::assertNotNull($mount);
        self::assertSame('/var/www/backend/var/cache/prod/pools/system', $mount['mountPath'] ?? null);
    }

    public function testItBoundsTheLockWait(): void
    {
        $variable = KubernetesManifests::firstWith($this->container(), 'env', 'name', 'PGOPTIONS');
        self::assertNotNull($variable);
        self::assertStringContainsString('-c lock_timeout=5s', KubernetesManifests::text($variable['value'] ?? null));
    }

    /**
     * Aucune valeur du client dans l'argv de kubectl ni dans le manifeste :
     * la ConfigMap est montée en lecture seule et lue par le script.
     */
    public function testItReadsItsParametersFromTheMountedConfigMap(): void
    {
        $volume = KubernetesManifests::firstWith($this->podSpec(), 'volumes', 'name', self::CONFIG_MAP);
        self::assertNotNull($volume);
        self::assertSame(self::CONFIG_MAP, $volume['configMap']['name'] ?? null);

        $mount = KubernetesManifests::firstWith($this->container(), 'volumeMounts', 'name', self::CONFIG_MAP);
        self::assertNotNull($mount);
        self::assertSame(self::MOUNT, $mount['mountPath'] ?? null);
        self::assertTrue($mount['readOnly'] ?? false);

        $command = KubernetesManifests::text($this->container()['command'] ?? null);
        self::assertStringContainsString('app:mcp:client:register', $command);
        self::assertStringContainsString('--no-interaction', $command);
        foreach (['client-id', 'name', 'redirect-uris'] as $key) {
            self::assertStringContainsString(self::MOUNT.'/'.$key, $command);
        }
        self::assertStringNotContainsString('eval', $command);

        // Seul le placeholder de l'image est substitué par tools/run-job.sh.
        preg_match_all('/\$\{([A-Z_]+)\}/', KubernetesManifests::base()->source(self::MANIFEST), $matches);
        self::assertSame(['BACKEND_IMAGE'], array_values(array_unique($matches[1])));
    }

    /**
     * @return array<mixed>
     */
    private function container(): array
    {
        return KubernetesManifests::base()->container(self::MANIFEST, 'Job', 'mcp-client-register');
    }

    /**
     * @return array<mixed>
     */
    private function podSpec(): array
    {
        return KubernetesManifests::base()->podSpec(self::MANIFEST, 'Job');
    }

    /**
     * @return array<mixed>
     */
    private function job(): array
    {
        return KubernetesManifests::base()->resource(self::MANIFEST, 'Job');
    }
}
