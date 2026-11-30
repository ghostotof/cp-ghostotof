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
 * backend. Symfony route sur l'URI brute : `UrlMatcher::match` en décode tout
 * `%XX` (`rawurldecode` complet, `%2F` compris) avant de comparer, et ne résout
 * aucun `..`. Un chemin brut que nginx normalise en l'un des chemins sortis de
 * la Basic Auth (`PreprodBasicAuthEscapes::paths()`) mais que Symfony route
 * vers une AUTRE route contourne donc la Basic Auth.
 *
 * Deux gardes, sur TOUTES les routes du backend (le chemin brut est libre : une
 * route hors `/api` devient joignable par un chemin brut qui se normalise en
 * `/api/mcp`) :
 *  1. liste fermée d'exigences (ADMITTED_REQUIREMENTS) : toute exigence de
 *     paramètre absente de la liste fait rougir, et chaque exigence admise doit
 *     refuser « / » ;
 *  2. simulation dirigée par le but : pour chaque route et chaque chemin hors
 *     Basic Auth, les chemins bruts bâtis du répertoire statique de la route,
 *     d'une tête (`x` répété ou le gabarit rempli), de segments point
 *     (`..`, `%2e%2e`, `%2E%2E`, `.%2e`, `%2e.`, séparés par `/`, `%2F` ou `%2f`)
 *     et d'une queue du chemin visé ; seuls ceux que nginx lit ce chemin sont
 *     soumis au vrai `UrlMatcher`, la route seule. Aucun gabarit de valeurs :
 *     une variable à défaut omise, une route qui capte le chemin brut, deux `..`
 *     d'affilée sont couverts. Les bornes sont dérivées de la route (voir
 *     `rawPathsReadAs`) ; une route plus profonde que MAX_TEMPLATE_SEGMENTS fait
 *     échouer le test au lieu d'être essayée en partie.
 *
 * Limites. Le routeur lu est celui de l'environnement `test` : une route
 * chargée seulement dans un autre environnement (`when@prod`) ou filtrée par
 * `condition:` échapperait (à ce jour, aucune : seul `when@dev` existe, dans
 * `config/routes/framework.yaml`). Les essais sont bornés par la profondeur de la route et des chemins visés ;
 * la simulation joue l'hôte et le schéma de la préprod, et toute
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

    /**
     * Segments de la route après son répertoire statique : au-delà, la simulation
     * échoue et demande une relecture plutôt que de se dégrader. La plus profonde
     * des routes lues en compte 1 ; 6 laisse de la marge sans faire exploser les essais.
     */
    private const int MAX_TEMPLATE_SEGMENTS = 6;

    /** Graphies d'un segment point : nginx comme `UrlMatcher` décodent tout `%XX`, elles sont équivalentes pour eux. */
    private const array DOT_FORMS = ['..', '%2e%2e', '%2E%2E', '.%2e', '%2e.'];

    /** Séparateurs entre segments : `/` et ses deux graphies encodées, décodées aussi avant la comparaison. */
    private const array SEPARATORS = ['/', '%2F', '%2f'];

    /** Chemins bruts soumis au routeur par la dernière simulation (remis à zéro à chaque simulation). */
    private int $cases = 0;

    /** Segments point : jamais admis par une exigence. */
    private const array DOT_PROBES = ['.', '..', '%2e%2e', '%2E%2E'];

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
        self::assertGreaterThan(0, $this->cases, 'Aucun chemin brut simulé : le garde ne verrait rien.');
    }

    public function testEachPathOutsideBasicAuthIsServedByItsRoute(): void
    {
        $collection = $this->routes();
        $served = array_keys(PreprodBasicAuthEscapes::SYMFONY_ROUTE_NAMES);
        self::assertSame(['/healthz'], array_values(array_diff(PreprodBasicAuthEscapes::paths(), $served)), '/healthz est servi par nginx ; tout autre chemin hors Basic Auth doit nommer sa route Symfony.');

        foreach (PreprodBasicAuthEscapes::SYMFONY_ROUTE_NAMES as $path => $expected) {
            $route = $collection->get($expected);
            self::assertInstanceOf(Route::class, $route, $path.' : la route « '.$expected.' » n\'existe pas.');
            $context = new RequestContext('', $route->getMethods()[0] ?? 'GET', self::PREPROD_HOST, 'https');
            $match = new UrlMatcher($collection, $context)->match($path);
            self::assertSame($expected, $match['_route'], $path.' : servi par une autre route que celle prévue.');
        }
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

    public function testTheSimulationFlagsTwoDotSegmentsInARowOnFourVariables(): void
    {
        $collection = new RouteCollection();
        // `/api/backoffice/x/../../mcp` : quatre segments, quatre variables, et nginx lit `/api/mcp`.
        $collection->add('fourVariables', new Route('/api/backoffice/{a}/{b}/{c}/{d}'));

        self::assertContains('/api/backoffice/x/../../mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['fourVariables'] ?? []);
    }

    public function testTheSimulationFlagsAClimbOnFourVariablesAfterALongStaticPrefix(): void
    {
        $collection = new RouteCollection();
        // `/api/a/../../api/mcp` : la remontée sort du préfixe statique puis redescend.
        $collection->add('longPrefix', new Route('/api/a/{w}/{x}/{y}/{z}'));

        self::assertArrayHasKey('longPrefix', $this->normalizationOffences($collection));
    }

    public function testTheSimulationFlagsAnEncodedSlashBetweenDotSegmentsOnFourVariables(): void
    {
        $collection = new RouteCollection();
        $collection->add('encodedClimb', new Route('/api/q/{a}/{b}/{c}/{d}'));

        $offences = $this->normalizationOffences($collection)['encodedClimb'] ?? [];

        self::assertNotSame([], array_filter($offences, static fn (string $offence): bool => str_contains($offence, '..%2F')), 'Aucune remontée encodée `..%2F` essayée.');
    }

    public function testTheSimulationFlagsAnOptionalVariableLeftOut(): void
    {
        $collection = new RouteCollection();
        // Forme d'élément API Platform : `_format` a un défaut, donc `/api/backoffice/../mcp` est reconnu.
        $collection->add('item', new Route('/api/backoffice/{section}/{id}.{_format}', defaults: ['_format' => 'json']));

        self::assertContains('/api/backoffice/../mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['item'] ?? []);
    }

    public function testTheSimulationFlagsTwoOptionalVariablesLeftOut(): void
    {
        $collection = new RouteCollection();
        $collection->add('defaults', new Route('/api/backoffice/{a}/{b}/{c}/{d}', defaults: ['c' => 'c', 'd' => 'd']));

        self::assertContains('/api/backoffice/../mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['defaults'] ?? []);
    }

    public function testTheSimulationFlagsARouteThatCapturesAnEscapedPathItself(): void
    {
        $collection = new RouteCollection();
        // `/api/mcp` brut est lui-même reconnu par cette route, qui n'est pas celle qui le sert.
        $collection->add('capture', new Route('/api/{a}.{_format}', defaults: ['_format' => 'json']));

        self::assertContains('/api/mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['capture'] ?? []);
    }

    public function testTheSimulationFailsWhenARouteIsDeeperThanItsBound(): void
    {
        $collection = new RouteCollection();
        $collection->add('tooDeep', new Route('/api/'.implode('/', array_map(static fn (int $i): string => '{v'.$i.'}', range(1, 12)))));

        try {
            $this->normalizationOffences($collection);
        } catch (AssertionFailedError $failure) {
            self::assertStringContainsString('tooDeep', $failure->getMessage());
            self::assertStringContainsString('relecture', $failure->getMessage());

            return;
        }
        self::fail('Une route plus profonde que la borne doit faire échouer la simulation, jamais la dégrader en silence.');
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
     * Simulation dirigée par le but : pour chaque route R et chaque chemin E hors
     * Basic Auth (autre que le chemin même de R), tous les chemins bruts que nginx
     * lit E et que R reconnaît seule. Les chemins sont construits à partir de R
     * et de E, jamais d'un gabarit de valeurs : une variable à défaut omise, une
     * route qui capte E brut ou une remontée sur un grand nombre de variables sont
     * donc vues comme les autres.
     *
     * @return array<string, list<string>> les chemins bruts fautifs, par nom de route
     */
    private function normalizationOffences(RouteCollection $collection): array
    {
        $this->cases = 0;
        $offences = [];
        foreach ($collection as $name => $route) {
            $this->assertTheSimulationCovers($name, $route);
            $own = new RouteCollection();
            $own->add($name, $route);
            $matcher = new UrlMatcher($own, new RequestContext('', 'GET', self::PREPROD_HOST, 'https'));

            foreach (PreprodBasicAuthEscapes::paths() as $escaped) {
                if ($escaped === $route->getPath()) {
                    continue; // le chemin même de la route : c'est elle qui le sert
                }
                foreach ($this->rawPathsReadAs($name, $route, $escaped) as $raw) {
                    ++$this->cases;
                    if ($this->routeAccepts($name, $matcher, $raw)) {
                        $offences[$name][] = \sprintf('%s est routé ici mais nginx le lit %s', $raw, $escaped);
                    }
                }
            }
        }

        return $offences;
    }

    /**
     * Les chemins bruts que nginx normalise en $escaped, bâtis comme
     * `<répertoire statique de la route>` + une tête + `j` segments point + une queue
     * de $escaped, avec toutes les graphies des points et du séparateur.
     *
     * Bornes. Un segment de variable `[^/]+` vaut exactement un segment du chemin
     * brut, donc le chemin routé a au plus autant de segments que le gabarit
     * après son répertoire statique (n) ; une exigence qui accepterait « / » en
     * absorberait davantage, d'où la marge de la profondeur de $escaped. Total
     * des segments : n + profondeur de $escaped. Têtes : `x` répété (une variable
     * remplie) ou le gabarit tronqué, variables remplies par `x` (segments
     * statiques conservés). Remontées : au plus jusqu'à la racine. Queues : tous
     * les suffixes de $escaped. Une route à plus de MAX_TEMPLATE_SEGMENTS segments
     * fait échouer le test : les essais ne sont jamais réduits en silence.
     * Les graphies sont équivalentes pour `UrlMatcher` (décodage complet) comme
     * pour nginx ; une graphie unique par chemin brut suffit donc.
     *
     * @return list<string>
     */
    private function rawPathsReadAs(string $name, Route $route, string $escaped): array
    {
        [$directory, $segments] = $this->staticDirectoryAndSegments($route);
        if (\count($segments) > self::MAX_TEMPLATE_SEGMENTS) {
            self::fail(\sprintf('La route « %s » a %d segments après son répertoire statique (borne %d) : la simulation ne couvre pas cette profondeur, relecture et borne à revoir.', $name, \count($segments), self::MAX_TEMPLATE_SEGMENTS));
        }

        $escapedSegments = explode('/', trim($escaped, '/'));
        $budget = \count($segments) + \count($escapedSegments);
        $directoryDepth = substr_count($directory, '/') - 1;

        $heads = [];
        for ($i = 0; $i <= $budget; ++$i) {
            $heads[implode('/', array_fill(0, $i, 'x'))] = array_fill(0, $i, 'x');
        }
        for ($m = 0; $m <= \count($segments); ++$m) {
            $head = array_map(static fn (string $segment): string => (string) preg_replace('/\{!?\w+\}/', 'x', $segment), \array_slice($segments, 0, $m));
            $heads[implode('/', $head)] = $head;
        }

        $raws = [];
        // E brut et ses graphies encodées : une route peut le capter elle-même.
        foreach (self::SEPARATORS as $separator) {
            $raws['/'.implode($separator, $escapedSegments)] = true;
        }
        $raws[implode('', array_map(static fn (string $char): string => '%'.strtoupper(bin2hex($char)), str_split($escaped)))] = true;

        foreach ($heads as $head) {
            for ($j = 0; $j <= $directoryDepth + \count($head) && \count($head) + $j <= $budget; ++$j) {
                for ($k = 0; $k <= \count($escapedSegments); ++$k) {
                    $parts = [...$head, ...array_fill(0, $j, '..'), ...\array_slice($escapedSegments, $k)];
                    if ([] === $parts || \count($parts) > $budget + $directoryDepth) {
                        continue;
                    }
                    if (PreprodBasicAuthEscapes::nginxNormalize($directory.implode('/', $parts)) !== $escaped) {
                        continue;
                    }
                    foreach (0 === $j ? ['..'] : self::DOT_FORMS as $form) {
                        foreach (self::SEPARATORS as $separator) {
                            $raws[$directory.implode($separator, array_map(static fn (string $part): string => '..' === $part ? $form : $part, $parts))] = true;
                        }
                    }
                }
            }
        }

        // Garde-fou : une graphie qui ne se normaliserait pas en E ne prouverait rien.
        return array_values(array_filter(array_map(strval(...), array_keys($raws)), static fn (string $raw): bool => PreprodBasicAuthEscapes::nginxNormalize($raw) === $escaped));
    }

    /**
     * Répertoire statique de la route (son préfixe compilé ramené au dernier `/`)
     * et segments restants du gabarit.
     *
     * @return array{string, list<string>}
     */
    private function staticDirectoryAndSegments(Route $route): array
    {
        $template = $route->getPath();
        $prefix = $route->compile()->getStaticPrefix();
        if (!str_starts_with($template, $prefix)) {
            $prefix = '/';
        }
        if ('/' === ($template[\strlen($prefix)] ?? '')) {
            $prefix .= '/';
        }
        $directory = substr($prefix, 0, (int) strrpos($prefix, '/') + 1);
        $remainder = substr($template, \strlen($directory));

        return [$directory, '' === $remainder ? [] : explode('/', $remainder)];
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
