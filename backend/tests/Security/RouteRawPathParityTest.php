<?php

declare(strict_types=1);

namespace App\Tests\Security;

use PHPUnit\Framework\AssertionFailedError;
use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;
use Symfony\Component\Routing\Exception\MethodNotAllowedException;
use Symfony\Component\Routing\Exception\ResourceNotFoundException;
use Symfony\Component\Routing\Matcher\UrlMatcher;
use Symfony\Component\Routing\RequestContext;
use Symfony\Component\Routing\Route;
use Symfony\Component\Routing\RouteCollection;

/**
 * Garde C3 de l'audit de sécurité (#653) : nginx et Symfony lisent le chemin
 * pareil, ou ne le lisent jamais comme un chemin sorti de la Basic Auth.
 *
 * Mécanisme. ingress-nginx normalise le chemin (`%2F` et `%2E` décodés, `//`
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
 *     d'essai (`..`, `.`, `x`, `..%2F..`, `x%2F..`, et deux remontées vers `/api/mcp`) que `UrlMatcher` accepte
 *     réellement ; le chemin obtenu est normalisé comme nginx le ferait et ne
 *     doit pas tomber sur un chemin sorti de la Basic Auth, sauf s'il est le
 *     chemin même de la route. Cela couvre le défaut `[^/]+`, qui accepte `..`.
 *
 * Limites. Le routeur lu est celui de l'environnement `test` : une route
 * chargée seulement dans un autre environnement (`when@prod`) ou filtrée par
 * `condition:` échapperait (à ce jour, aucune : seul `when@dev` existe, dans
 * `config/routes/framework.yaml`). Les valeurs d'essai sont un échantillon, non
 * une preuve ; la simulation ignore l'hôte et la méthode. La liste des chemins
 * sortis est recopiée de `PreprodBasicAuthScopeTest::ESCAPING_ROUTES` (les
 * `Exact`) : à tenir en parité.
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

    /** Chemins `Exact` hors Basic Auth en préprod (`PreprodBasicAuthScopeTest::ESCAPING_ROUTES`). */
    private const array BASIC_AUTH_ESCAPING_PATHS = [
        '/healthz',
        '/.well-known/oauth-protected-resource/api/mcp',
        '/.well-known/oauth-authorization-server/api/oauth',
        '/api/mcp',
        '/api/oauth/token',
        '/api/oauth/revoke',
    ];

    /** Valeurs d'essai d'une variable ; `x` est le témoin inoffensif. */
    private const array PROBE_VALUES = ['..', '.', 'x', '..%2F..', 'x%2F..', '..%2Fmcp', '..%2F..%2Fapi%2Fmcp'];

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
            $own = new RouteCollection();
            $own->add($name, $route);
            $matcher = new UrlMatcher($own, new RequestContext());
            $template = $route->getPath();
            $variables = array_map(static fn (mixed $v): string => \is_string($v) ? $v : get_debug_type($v), array_values($route->compile()->getPathVariables()));

            foreach ($this->substitutions($variables) as $values) {
                $raw = $this->fill($template, $values);
                if (!$this->routeAccepts($matcher, $raw)) {
                    continue; // l'exigence refuse cette valeur : nginx et Symfony ne la verront jamais
                }
                $normalized = $this->nginxNormalize($raw);
                if (\in_array($normalized, self::BASIC_AUTH_ESCAPING_PATHS, true) && $normalized !== $template) {
                    $offences[$name][] = \sprintf('%s est routé ici mais nginx le lit %s', $raw, $normalized);
                }
            }
        }

        return $offences;
    }

    /**
     * Combinaisons de valeurs d'essai, une valeur par variable.
     *
     * @param list<string> $variables
     *
     * @return list<array<string, string>>
     */
    private function substitutions(array $variables): array
    {
        $combinations = [[]];
        foreach ($variables as $variable) {
            $next = [];
            foreach ($combinations as $combination) {
                foreach (self::PROBE_VALUES as $value) {
                    $next[] = $combination + [$variable => $value];
                }
            }
            $combinations = $next;
        }

        return $combinations;
    }

    /**
     * @param array<string, string> $values
     */
    private function fill(string $template, array $values): string
    {
        return (string) preg_replace_callback(
            '/\{(\w+)\}/',
            static fn (array $m): string => $values[$m[1]] ?? $m[0],
            $template,
        );
    }

    /** La route seule reconnaît-elle ce chemin brut ? (une méthode refusée vaut reconnu) */
    private function routeAccepts(UrlMatcher $matcher, string $raw): bool
    {
        try {
            $matcher->match($raw);

            return true;
        } catch (MethodNotAllowedException) {
            return true;
        } catch (ResourceNotFoundException) {
            return false;
        }
    }

    /** Normalisation d'ingress-nginx : décodage `%2F`/`%2E`, fusion des `/`, segments point (RFC 3986 §5.2.4). */
    private function nginxNormalize(string $raw): string
    {
        $path = str_ireplace(['%2f', '%2e'], ['/', '.'], $raw);
        $path = (string) preg_replace('#/{2,}#', '/', $path);

        $output = [];
        $segments = explode('/', $path);
        $last = array_key_last($segments);
        foreach ($segments as $index => $segment) {
            if ('..' === $segment) {
                if (\count($output) > 1) {
                    array_pop($output);
                }
                if ($index === $last) {
                    $output[] = '';
                }
            } elseif ('.' === $segment) {
                if ($index === $last) {
                    $output[] = '';
                }
            } else {
                $output[] = $segment;
            }
        }

        return implode('/', $output);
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
