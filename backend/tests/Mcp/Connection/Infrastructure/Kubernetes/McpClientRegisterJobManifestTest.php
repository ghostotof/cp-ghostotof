<?php

declare(strict_types=1);

namespace App\Tests\Mcp\Connection\Infrastructure\Kubernetes;

use App\Tests\Support\KubernetesManifests;
use PHPUnit\Framework\Attributes\DataProvider;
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
        $kustomizations = [
            'base' => KubernetesManifests::base(),
            'preprod' => KubernetesManifests::overlay('preprod'),
            'prod' => KubernetesManifests::overlay('prod'),
        ];
        foreach ($kustomizations as $name => $manifests) {
            self::assertStringNotContainsString(
                self::MANIFEST,
                $manifests->source('kustomization.yaml'),
                \sprintf('La kustomization « %s » ne doit pas lister le Job d\'enregistrement.', $name),
            );
        }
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

    /** Pod et initContainer durcis comme les autres Jobs du backend. */
    public function testThePodAndTheInitContainerAreHardened(): void
    {
        $spec = $this->podSpec();
        self::assertSame(
            ['fsGroup' => 10001, 'seccompProfile' => ['type' => 'RuntimeDefault']],
            $spec['securityContext'] ?? null,
        );

        $init = KubernetesManifests::firstWith($spec, 'initContainers', 'name', 'seed-cache-system');
        self::assertNotNull($init);
        $context = $init['securityContext'] ?? null;
        self::assertIsArray($context);
        self::assertTrue($context['runAsNonRoot'] ?? null);
        self::assertTrue($context['readOnlyRootFilesystem'] ?? null);
        self::assertFalse($context['allowPrivilegeEscalation'] ?? null);
        self::assertSame(['drop' => ['ALL']], $context['capabilities'] ?? null);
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
        // La commande se termine par l'appel de la console, options du client comprises.
        self::assertMatchesRegularExpression(
            '~exec php bin/console app:mcp:client:register --no-interaction \\\\\n'
            .'\s+--client-id="\$client_id" \\\\\n'
            .'\s+--name="\$client_name" "\$@"\s*$~',
            $command,
        );

        // Seul le placeholder de l'image est substitué par tools/run-job.sh.
        preg_match_all('/\$\{([A-Z_]+)\}/', KubernetesManifests::base()->source(self::MANIFEST), $matches);
        self::assertSame(['BACKEND_IMAGE'], array_values(array_unique($matches[1])));
    }

    /**
     * Un fichier `redirect-uris` écrit sous Windows (CRLF), précédé d'un BOM
     * UTF-8, avec des lignes vides ou de blancs et des blancs autour des URI,
     * ne doit produire ni `\r`, ni BOM, ni blanc collé à l'URI, ni
     * `--redirect-uri=` vide. `client-id` et `name` en CRLF perdent leur `\r`.
     */
    public function testBomBlanksAndCarriageReturnsOfTheConfigFilesAreNeutralised(): void
    {
        [$status, $output] = $this->runRegisterCommand([
            'client-id' => "client.example\r\n",
            'name' => "Client Example\r\n",
            'redirect-uris' => "\xEF\xBB\xBFhttps://a.example/cb\r\n\r\n   \t \n  https://b.example/cb \t\r\n\thttps://c.example/cb",
        ]);

        self::assertSame(0, $status, implode("\n", $output));
        self::assertSame([
            '[app:mcp:client:register]',
            '[--no-interaction]',
            '[--client-id=client.example]',
            '[--name=Client Example]',
            '[--redirect-uri=https://a.example/cb]',
            '[--redirect-uri=https://b.example/cb]',
            '[--redirect-uri=https://c.example/cb]',
        ], $output);
    }

    /**
     * Un fichier de la ConfigMap absent arrête le Job avec un message : la
     * console n'est jamais lancée, donc jamais sans `--redirect-uri`.
     *
     * @return iterable<string, array{string}>
     */
    public static function missingFiles(): iterable
    {
        yield 'client-id' => ['client-id'];
        yield 'name' => ['name'];
        yield 'redirect-uris' => ['redirect-uris'];
    }

    #[DataProvider('missingFiles')]
    public function testAMissingConfigFileStopsTheJobWithoutLaunchingTheConsole(string $missing): void
    {
        $files = [
            'client-id' => 'client.example',
            'name' => 'Client Example',
            'redirect-uris' => 'https://a.example/cb',
        ];
        unset($files[$missing]);

        [$status, $output] = $this->runRegisterCommand($files);

        self::assertNotSame(0, $status, implode("\n", $output));
        self::assertNotSame([], $output, 'Un message doit expliquer l\'arrêt.');
        self::assertStringContainsString($missing, implode("\n", $output));
        foreach ($output as $line) {
            self::assertStringNotContainsString('[app:mcp:client:register]', $line, 'La console ne doit pas être lancée.');
        }
    }

    /**
     * Un fichier présent mais vide après assainissement (vide, blancs, BOM seul,
     * CR seuls) arrête le Job avec un message qui nomme le fichier : jamais de
     * console sans `--redirect-uri`, ni avec un `--client-id=` ou un `--name=` vide.
     *
     * @return iterable<string, array{string, string}>
     */
    public static function blankFiles(): iterable
    {
        foreach (['client-id', 'name', 'redirect-uris'] as $file) {
            yield $file.' vide' => [$file, ''];
            yield $file.' de blancs' => [$file, "  \t \r\n\n   \n"];
            yield $file.' BOM seul' => [$file, "\xEF\xBB\xBF"];
            yield $file.' BOM et blancs' => [$file, "\xEF\xBB\xBF \r\n \t"];
        }
    }

    #[DataProvider('blankFiles')]
    public function testABlankConfigFileStopsTheJobWithoutLaunchingTheConsole(string $blank, string $content): void
    {
        $files = [
            'client-id' => 'client.example',
            'name' => 'Client Example',
            'redirect-uris' => 'https://a.example/cb',
        ];
        $files[$blank] = $content;

        [$status, $output] = $this->runRegisterCommand($files);

        self::assertNotSame(0, $status, implode("\n", $output));
        self::assertStringContainsString($blank, implode("\n", $output));
        foreach ($output as $line) {
            self::assertStringNotContainsString('[app:mcp:client:register]', $line, 'La console ne doit pas être lancée.');
        }
    }

    /**
     * `client-id` et `name` subissent le même assainissement que les URI : BOM
     * en tête, blancs de début et de fin retirés.
     */
    public function testClientIdAndNameAreTrimmedLikeTheUris(): void
    {
        [$status, $output] = $this->runRegisterCommand([
            'client-id' => "\xEF\xBB\xBF  client.example \t\r\n",
            'name' => "\xEF\xBB\xBF\tClient Example  \r\n",
            'redirect-uris' => 'https://a.example/cb',
        ]);

        self::assertSame(0, $status, implode("\n", $output));
        self::assertSame([
            '[app:mcp:client:register]',
            '[--no-interaction]',
            '[--client-id=client.example]',
            '[--name=Client Example]',
            '[--redirect-uri=https://a.example/cb]',
        ], $output);
    }

    /**
     * Un `client-id` ou un `name` sur plusieurs lignes non vides ferait passer
     * un saut de ligne dans `--client-id=…` / `--name=…` (F10) : refusé, la
     * console n'est pas lancée, le message nomme le fichier. Une fin de ligne
     * ou des lignes vides autour de l'unique ligne restent acceptées.
     *
     * @return iterable<string, array{string, string}>
     */
    public static function multiLineValues(): iterable
    {
        yield 'client-id sur deux lignes' => ['client-id', "a\nb"];
        yield 'name sur deux lignes' => ['name', "Client\nExample"];
        yield 'client-id sur deux lignes en CRLF' => ['client-id', "a\r\nb\r\n"];
    }

    #[DataProvider('multiLineValues')]
    public function testMultiLineClientIdOrNameIsRefused(string $file, string $content): void
    {
        $files = [
            'client-id' => 'client.example',
            'name' => 'Client Example',
            'redirect-uris' => 'https://a.example/cb',
        ];
        $files[$file] = $content;

        [$status, $output] = $this->runRegisterCommand($files);

        self::assertNotSame(0, $status, implode("\n", $output));
        self::assertStringContainsString($file, implode("\n", $output));
        foreach ($output as $line) {
            self::assertStringNotContainsString('[app:mcp:client:register]', $line, 'La console ne doit pas être lancée.');
        }
    }

    public function testSingleLineValueWithSurroundingBlankLinesIsAccepted(): void
    {
        [$status, $output] = $this->runRegisterCommand([
            'client-id' => "\n  client.example  \n\n",
            'name' => "Client Example\n",
            'redirect-uris' => 'https://a.example/cb',
        ]);

        self::assertSame(0, $status, implode("\n", $output));
        self::assertContains('[--client-id=client.example]', $output);
        self::assertContains('[--name=Client Example]', $output);
    }

    /**
     * Exécute la commande du Job telle quelle sous `sh`, la console remplacée
     * par un `printf` qui rend chaque argument entre crochets.
     *
     * @param array<string, string> $files contenu des fichiers de la ConfigMap, par nom
     *
     * @return array{int, list<string>} code de sortie et lignes de sortie
     */
    private function runRegisterCommand(array $files): array
    {
        $dir = sys_get_temp_dir().'/mcp-register-'.bin2hex(random_bytes(6));
        self::assertTrue(mkdir($dir, 0700));
        try {
            foreach ($files as $name => $content) {
                file_put_contents($dir.'/'.$name, $content);
            }

            // `command` est ['sh', '-c', <script>] : le script est le troisième élément.
            $command = $this->container()['command'] ?? null;
            self::assertIsArray($command);
            self::assertSame(['sh', '-c'], \array_slice($command, 0, 2));
            $script = KubernetesManifests::text($command[2] ?? null);
            $script = str_replace(
                ['exec php bin/console', self::MOUNT],
                ["exec printf '[%s]\\n'", $dir],
                $script,
            );
            self::assertStringContainsString($dir, $script);
            self::assertStringContainsString("printf '[%s]", $script);

            $output = [];
            $status = 0;
            exec('sh -c '.escapeshellarg($script).' 2>&1', $output, $status);

            return [$status, $output];
        } finally {
            $left = glob($dir.'/*');
            foreach (false === $left ? [] : $left as $file) {
                unlink($file);
            }
            rmdir($dir);
        }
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
