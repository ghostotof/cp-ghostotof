<?php

declare(strict_types=1);

namespace App\Tests\Security;

use App\Tests\Support\PreprodBasicAuthEscapes;
use PHPUnit\Framework\AssertionFailedError;
use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;
use Symfony\Component\Routing\Exception\MethodNotAllowedException;
use Symfony\Component\Routing\Exception\ResourceNotFoundException;
use Symfony\Component\Routing\Matcher\UrlMatcher;
use Symfony\Component\Routing\RequestContext;
use Symfony\Component\Routing\Route;
use Symfony\Component\Routing\RouteCollection;
use Throwable;

/**
 * Garde C3 de l'audit de sécurité (#653) : nginx et Symfony lisent le chemin
 * pareil, ou ne le lisent jamais comme un chemin sorti de la Basic Auth.
 *
 * Mécanisme. ingress-nginx normalise le chemin (toute séquence `%XX` décodée, `//`
 * fusionnés, segments `.` et `..` résolus) pour choisir sa `location`, donc en
 * préprod l'objet Ingress avec ou sans Basic Auth, puis transmet l'URI BRUTE au
 * backend. Symfony route sur l'URI brute, décode `%2F` avant de comparer et ne
 * résout aucun `..`. Un chemin brut que nginx normalise en l'un des chemins
 * sortis de la Basic Auth (BASIC_AUTH_ESCAPING_PATHS) mais que Symfony route
 * vers une AUTRE route contourne donc la Basic Auth.
 *
 * Deux gardes, sur TOUTES les routes du backend (le chemin brut est libre : une
 * route hors `/api` devient joignable par un chemin brut qui se normalise en
 * `/api/mcp`) :
 *  1. liste fermée d'exigences (ADMITTED_REQUIREMENTS) : toute exigence de
 *     paramètre absente de la liste fait rougir, et chaque exigence admise doit
 *     refuser « / » ;
 *  2. simulation : pour chaque route, chaque variable reçoit des valeurs
 *     d'essai (`..`, `.`, `%2e%2e`, `x`, des remontées encodées, chaque segment littéral des
 *     chemins hors Basic Auth, calculé) que `UrlMatcher` accepte réellement ; le chemin obtenu est normalisé comme nginx le ferait (`rawurldecode` de tout le chemin) et ne
 *     doit pas tomber sur un chemin sorti de la Basic Auth, sauf s'il est le
 *     chemin même de la route. Cela couvre le défaut `[^/]+`, qui accepte `..`.
 *
 * Limites. Le routeur lu est celui de l'environnement `test` : une route
 * chargée seulement dans un autre environnement (`when@prod`) ou filtrée par
 * `condition:` échapperait (à ce jour, aucune : seul `when@dev` existe, dans
 * `config/routes/framework.yaml`). Les valeurs d'essai sont un échantillon, non
 * une preuve ; la simulation joue l'hôte et le schéma de la préprod, et toute
 * route qui demande autre chose (hôte, schéma, condition) fait échouer le test.
 * La liste des chemins sortis vient de {@see PreprodBasicAuthEscapes}, lue aussi
 * par `PreprodBasicAuthScopeTest` : une seule source.
 */
final class RouteRawPathParityTest extends KernelTestCase
{
    /**
     * Exigences relues : chacune refuse « / » (vérifié plus bas) et refuse un
     * segment point. Toute autre exigence est refusée tant qu'elle n'est pas relue.
     */
    private const array ADMITTED_REQUIREMENTS = [
        '\d+',
        '[0-9a-f]{8}-[0-9a-f]{4}-[13-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}',
    ];

    private const string PREPROD_HOST = 'preprod.cp-ghostotof.com';

    /** Borne du produit complet des essais ; au-delà, les paires point + littéral seules. */
    private const int MAX_COMBINATIONS = 20000;

    /** Combinaisons essayées par la dernière lecture des routes. */
    private int $cases = 0;

    /** Segments point : jamais admis par une exigence. */
    private const array DOT_PROBES = ['.', '..', '%2e%2e', '%2E%2E'];

    /** Valeurs d'essai d'une variable ; `x` est le témoin inoffensif. */
    private const array PROBE_VALUES = ['..', '.', 'x', '..%2F..', 'x%2F..', '..%2Fmcp', '..%2F..%2Fapi%2Fmcp', '%2e%2e', '%2E%2E'];

    /** Valeurs d'essai d'une exigence : toute exigence qui en reconnaît une accepte un `/`. */
    private const array SLASH_PROBES = ['a/b', '1/1', '/'];

    public function testEveryRequirementOfTheBackendIsReviewed(): void
    {
        self::assertSame([], $this->unreviewedRequirements($this->routes()), 'Une exigence de paramètre n\'est pas dans la liste relue (C3).');
    }

    public function testAdmittedRequirementsRefuseASlash(): void
    {
        foreach (self::ADMITTED_REQUIREMENTS as $requirement) {
            foreach (self::SLASH_PROBES as $probe) {
                self::assertFalse($this->requirementMatches($requirement, $probe), \sprintf('L\'exigence admise « %s » accepte « %s ».', $requirement, $probe));
            }
        }
    }

    public function testNoRouteIsReadByNginxAsAPathLeftOutOfBasicAuth(): void
    {
        self::assertSame([], $this->normalizationOffences($this->routes()), 'Un chemin brut routé par Symfony est lu par nginx comme un chemin sorti de la Basic Auth (C3).');
    }

    public function testTheGuardSeesTheRoutesAndTheirRequirements(): void
    {
        $routes = $this->routes();
        $withRequirements = 0;
        $withVariables = 0;
        foreach ($routes as $route) {
            $withRequirements += [] !== $route->getRequirements() ? 1 : 0;
            $withVariables += [] !== $route->compile()->getPathVariables() ? 1 : 0;
        }

        self::assertGreaterThan(0, $withRequirements, 'Aucune exigence lue : le garde ne verrait rien.');
        self::assertGreaterThan(0, $withVariables, 'Aucune route à variable lue : la simulation ne verrait rien.');

        $this->normalizationOffences($routes);
        self::assertGreaterThan(0, $this->cases, 'Aucune combinaison simulée : le garde ne verrait rien.');
    }

    public function testTheGuardFlagsRequirementsThatAreNotReviewed(): void
    {
        $collection = new RouteCollection();
        $collection->add('greedy', new Route('/api/x/{rest}', requirements: ['rest' => '.+']));
        $collection->add('greedyInline', new Route('/api/y/{rest<[^?]*>}'));
        $collection->add('structured', new Route('/api/z/{a}/{b}', requirements: ['a' => '\d+/\d+']));
        $collection->add('elsewhere', new Route('/other/{rest}', requirements: ['rest' => '.+']));
        $collection->add('numeric', new Route('/api/ok/{id}', requirements: ['id' => '\d+']));
        $collection->add('default', new Route('/api/default/{name}'));

        $offences = $this->unreviewedRequirements($collection);

        self::assertSame(['greedy', 'greedyInline', 'structured', 'elsewhere'], array_keys($offences));
        self::assertStringContainsString('exigence non relue : .+', $offences['greedy'][0]);
    }

    public function testTheSimulationFlagsADefaultParameterThatAcceptsADotSegment(): void
    {
        $collection = new RouteCollection();
        // `[^/]+` par défaut : `/api/backoffice/../mcp` et `/api/backoffice/..%2Fmcp` sont reconnus.
        $collection->add('dotSegment', new Route('/api/backoffice/{section}/mcp'));

        $offences = $this->normalizationOffences($collection);

        self::assertArrayHasKey('dotSegment', $offences);
        self::assertContains('/api/backoffice/../mcp est routé ici mais nginx le lit /api/mcp', $offences['dotSegment']);
    }

    public function testTheSimulationFlagsARouteOutsideApi(): void
    {
        $collection = new RouteCollection();
        $collection->add('outside', new Route('/x/{p}/api/mcp'));

        self::assertArrayHasKey('outside', $this->normalizationOffences($collection));
    }

    public function testTheSimulationFlagsAnEncodedSlashThatAWideRequirementAccepts(): void
    {
        $collection = new RouteCollection();
        $collection->add('wide', new Route('/api/x/{p}', requirements: ['p' => '.+']));

        self::assertArrayHasKey('wide', $this->normalizationOffences($collection));
    }

    public function testTheSimulationAcceptsRoutesThatCannotReachAnEscapedPath(): void
    {
        $collection = new RouteCollection();
        $collection->add('mcp', new Route('/api/mcp'));
        $collection->add('numeric', new Route('/api/backoffice/{id}/mcp', requirements: ['id' => '\d+']));
        $collection->add('leaf', new Route('/api/backoffice/things/{id}'));

        self::assertSame([], $this->normalizationOffences($collection));
    }

    public function testTheSimulationFlagsTwoTrailingVariablesThatReachAnEscapedPath(): void
    {
        $collection = new RouteCollection();
        // `/api/backoffice/../mcp` est routé ici (deux `[^/]+`) et nginx le lit `/api/mcp`.
        $collection->add('twoVariables', new Route('/api/backoffice/{section}/{action}'));

        $offences = $this->normalizationOffences($collection);

        self::assertArrayHasKey('twoVariables', $offences);
        self::assertContains('/api/backoffice/../mcp est routé ici mais nginx le lit /api/mcp', $offences['twoVariables']);
    }

    public function testTheSimulationFlagsAnEncodedDotSegmentOnTwoVariables(): void
    {
        $collection = new RouteCollection();
        $collection->add('encoded', new Route('/api/backoffice/{section}/{action}'));

        self::assertContains('/api/backoffice/%2E%2E/mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['encoded'] ?? []);
    }

    public function testNginxDecodesEveryPercentSequenceBeforeResolvingSegments(): void
    {
        self::assertSame('/api/mcp', PreprodBasicAuthEscapes::nginxNormalize('/ap%69/mcp'));
        self::assertSame('/api/mcp', PreprodBasicAuthEscapes::nginxNormalize('/api/%62ackoffice/%2e%2E/mcp'));
        self::assertSame('/api/mcp', PreprodBasicAuthEscapes::nginxNormalize('/api/x%2f..%2fmcp'));
        self::assertSame('/api/%6dcp', PreprodBasicAuthEscapes::nginxNormalize('/api/%256dcp'), 'Un seul décodage : %25 donne un % littéral.');
    }

    public function testAdmittedRequirementsRefuseADotSegment(): void
    {
        foreach (self::ADMITTED_REQUIREMENTS as $requirement) {
            foreach (self::DOT_PROBES as $probe) {
                self::assertFalse($this->requirementMatches($requirement, $probe), \sprintf('L\'exigence admise « %s » accepte le segment point « %s ».', $requirement, $probe));
            }
        }
    }

    public function testTheSimulationFailsOnARouteItCannotCover(): void
    {
        foreach ([
            'otherHost' => new Route('/api/x/{p}', host: 'autre.example.com'),
            'plainHttp' => new Route('/api/x/{p}', schemes: ['http']),
            'conditioned' => new Route('/api/x/{p}', condition: 'true'),
        ] as $name => $route) {
            $collection = new RouteCollection();
            $collection->add($name, $route);
            try {
                $this->normalizationOffences($collection);
            } catch (AssertionFailedError $failure) {
                self::assertStringContainsString($name, $failure->getMessage());

                continue;
            }
            self::fail($name.' : une route que la simulation ne couvre pas doit la faire échouer.');
        }
    }

    public function testTheSimulationCoversTheRoutesOfTheHostAndTheSchemeOfThePreprod(): void
    {
        $collection = new RouteCollection();
        $collection->add('preprodOnly', new Route('/api/backoffice/{section}/{action}', host: 'preprod.cp-ghostotof.com', schemes: ['https']));

        self::assertArrayHasKey('preprodOnly', $this->normalizationOffences($collection));
    }

    public function testARouteThatRefusesTheMethodStillCountsAsMatched(): void
    {
        $collection = new RouteCollection();
        $collection->add('postOnly', new Route('/api/backoffice/{section}/{action}', methods: ['POST']));

        self::assertArrayHasKey('postOnly', $this->normalizationOffences($collection));
    }

    public function testAnUnfilledVariableOfAnExclamationRouteIsFilled(): void
    {
        $collection = new RouteCollection();
        $collection->add('bang', new Route('/api/backoffice/{!section}/mcp'));

        self::assertArrayHasKey('bang', $this->normalizationOffences($collection));
    }

    public function testAnInvalidRequirementFailsInsteadOfCountingAsSafe(): void
    {
        $this->expectException(AssertionFailedError::class);

        $this->requirementMatches('(', 'x');
    }

    private function routes(): RouteCollection
    {
        self::bootKernel();
        $router = self::getContainer()->get('router');

        return $router->getRouteCollection();
    }

    /**
     * @return array<string, list<string>> les exigences non relues, par nom de route
     */
    private function unreviewedRequirements(RouteCollection $collection): array
    {
        $offences = [];
        foreach ($collection as $name => $route) {
            foreach ($route->getRequirements() as $parameter => $requirement) {
                if (!\is_string($requirement) || !\in_array($requirement, self::ADMITTED_REQUIREMENTS, true)) {
                    $shown = \is_string($requirement) ? $requirement : get_debug_type($requirement);
                    $offences[$name][] = \sprintf('%s : exigence non relue : %s ; vérifier qu\'elle refuse « / » et un segment point, puis l\'ajouter à ADMITTED_REQUIREMENTS', $parameter, $shown);
                }
            }
        }

        return $offences;
    }

    /**
     * @return array<string, list<string>> les chemins bruts fautifs, par nom de route
     */
    private function normalizationOffences(RouteCollection $collection): array
    {
        $offences = [];
        foreach ($collection as $name => $route) {
            $this->assertTheSimulationCovers($name, $route);
            $own = new RouteCollection();
            $own->add($name, $route);
            $matcher = new UrlMatcher($own, new RequestContext('', 'GET', self::PREPROD_HOST, 'https'));
            $template = $route->getPath();
            $variables = array_map(static fn (mixed $v): string => \is_string($v) ? $v : get_debug_type($v), array_values($route->compile()->getPathVariables()));

            foreach ($this->substitutions($variables) as $values) {
                $raw = $this->fill($template, $values);
                ++$this->cases;
                if (!$this->routeAccepts($name, $matcher, $raw)) {
                    continue; // l'exigence refuse cette valeur : nginx et Symfony ne la verront jamais
                }
                $normalized = PreprodBasicAuthEscapes::nginxNormalize($raw);
                if (\in_array($normalized, PreprodBasicAuthEscapes::paths(), true) && $normalized !== $template) {
                    $offences[$name][] = \sprintf('%s est routé ici mais nginx le lit %s', $raw, $normalized);
                }
            }
        }

        return $offences;
    }

    /**
     * La simulation joue l'hôte et le schéma de la préprod, sans condition : une
     * route qui en demande d'autres ne serait jamais reconnue, donc jamais
     * signalée. Elle fait échouer le test plutôt que d'être sautée.
     */
    private function assertTheSimulationCovers(string $name, Route $route): void
    {
        if ('' !== $route->getHost() && self::PREPROD_HOST !== $route->getHost()) {
            self::fail(\sprintf('La route « %s » porte l\'hôte « %s » : la simulation ne joue que %s.', $name, $route->getHost(), self::PREPROD_HOST));
        }
        if ([] !== $route->getSchemes() && ['https'] !== $route->getSchemes()) {
            self::fail(\sprintf('La route « %s » porte les schémas « %s » : la simulation ne joue que https.', $name, implode(', ', $route->getSchemes())));
        }
        if ('' !== $route->getCondition()) {
            self::fail(\sprintf('La route « %s » porte une condition : la simulation ne sait pas l\'évaluer.', $name));
        }
    }

    /**
     * Combinaisons de valeurs d'essai, une valeur par variable : le produit de
     * tous les essais et segments littéraux quand il reste borné ; au-delà, les
     * seules paires « segment point puis segment littéral » (une variable
     * `..`, la suivante `mcp`), les autres variables valant `x`.
     *
     * @param list<string> $variables
     *
     * @return list<array<string, string>>
     */
    private function substitutions(array $variables): array
    {
        $pool = array_values(array_unique([...self::PROBE_VALUES, ...PreprodBasicAuthEscapes::literalSegments()]));
        if (\count($pool) ** \count($variables) <= self::MAX_COMBINATIONS) {
            $combinations = [[]];
            foreach ($variables as $variable) {
                $next = [];
                foreach ($combinations as $combination) {
                    foreach ($pool as $value) {
                        $next[] = $combination + [$variable => $value];
                    }
                }
                $combinations = $next;
            }

            return $combinations;
        }

        $combinations = [];
        foreach (array_keys($variables) as $index) {
            foreach (self::DOT_PROBES as $dot) {
                foreach ([null, ...PreprodBasicAuthEscapes::literalSegments()] as $literal) {
                    $values = array_fill_keys($variables, 'x');
                    $values[$variables[$index]] = $dot;
                    if (null !== $literal && isset($variables[$index + 1])) {
                        $values[$variables[$index + 1]] = $literal;
                    }
                    $combinations[] = $values;
                }
            }
        }

        return $combinations;
    }

    /**
     * @param array<string, string> $values
     */
    private function fill(string $template, array $values): string
    {
        return (string) preg_replace_callback(
            '/\{!?(\w+)\}/',
            static fn (array $m): string => $values[$m[1]] ?? $m[0],
            $template,
        );
    }

    /**
     * La route seule reconnaît-elle ce chemin brut ? Une méthode refusée vaut
     * reconnu ; toute autre exception ferait taire la route : le test échoue.
     */
    private function routeAccepts(string $name, UrlMatcher $matcher, string $raw): bool
    {
        try {
            $matcher->match($raw);

            return true;
        } catch (MethodNotAllowedException) {
            return true;
        } catch (ResourceNotFoundException) {
            return false;
        } catch (Throwable $exception) {
            self::fail(\sprintf('La route « %s » lève %s sur %s : elle échapperait à la simulation (%s).', $name, $exception::class, $raw, $exception->getMessage()));
        }
    }

    /** Une exigence invalide fait échouer le test : jamais comptée comme sûre. */
    private function requirementMatches(string $requirement, string $subject): bool
    {
        // Délimiteur \x01 : il ne peut pas figurer dans une exigence de route lisible.
        $result = @preg_match("\x01^(?:".$requirement.")$\x01Du", $subject);
        if (false === $result) {
            self::fail(\sprintf('Exigence illisible par preg_match : « %s » (%s).', $requirement, preg_last_error_msg()));
        }

        return 1 === $result;
    }
}
