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
 *  2. recherche exhaustive bornée : pour chaque route et chaque chemin hors
 *     Basic Auth, une recherche en profondeur énumère TOUS les chemins (décodés)
 *     sous le répertoire statique de la route, de longueur bornée, sur un
 *     alphabet de segments : vide, `.`, `..`, une valeur que chaque exigence
 *     accepte, le gabarit rempli, les segments du chemin visé (et, pour une
 *     route large, les segments du répertoire et les morceaux statiques du
 *     gabarit). Ceux que nginx lit ce chemin sont déclinés dans
 *     toutes les graphies uniformes (`.`, `%2e`, `%2E` ; `..`, `%2e%2e`,
 *     `%2E%2E`, `.%2e`, `%2e.` ; séparateurs `/`, `%2F`, `%2f`) et soumis au
 *     vrai `UrlMatcher`, la route seule. La borne, l'alphabet et l'élagage sont
 *     justifiés sur `rawPathsReadAs` ; une route plus profonde que
 *     MAX_TEMPLATE_SEGMENTS fait échouer le test au lieu d'être essayée en partie.
 *
 * Limites. Le routeur lu est celui de l'environnement `test` : une route
 * chargée seulement dans un autre environnement (`when@prod`) ou filtrée par
 * `condition:` échapperait (à ce jour, aucune : seul `when@dev` existe, dans
 * `config/routes/framework.yaml`). La recherche est bornée par la profondeur de la route (voir `rawPathsReadAs`) ;
 * la simulation joue l'hôte et le schéma de la préprod, et toute
 * route qui demande autre chose (hôte, schéma, condition) fait échouer le test.
 * Barre finale en trop : en prod, `RedirectableCompiledUrlMatcher` rend un 301 sur un
 * chemin avec une barre finale en trop. Ce 301 ne sert aucun contenu, et sa cible reste
 * soumise aux mêmes Ingress (donc à la même Basic Auth) : le garde n'a rien à simuler.
 * Ce garde vérifie en revanche les routes avec les sept méthodes de HTTP_METHODS.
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
     * des routes lues en compte 2 à ce jour (`debug:router`, 2026-11-30, p. ex. `/api/backoffice/users/{id}/roles`) ;
     * 6 laisse de la marge sans faire exploser les essais.
     */
    private const int MAX_TEMPLATE_SEGMENTS = 6;

    /** Graphies d'un segment point : nginx comme `UrlMatcher` décodent tout `%XX`, elles sont équivalentes pour eux. */
    private const array DOT_FORMS = ['..', '%2e%2e', '%2E%2E', '.%2e', '%2e.'];

    /** Graphies d'un segment `.` : équivalentes de même pour nginx et `UrlMatcher`. */
    private const array SINGLE_DOT_FORMS = ['.', '%2e', '%2E'];

    /**
     * Valeurs candidates d'une variable : la première que son exigence accepte la
     * représente (défaut, `\d+`, UUID). Aucune : le test échoue (relecture).
     */
    private const array VALUE_CANDIDATES = ['x', '1', '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b'];

    /** Séparateurs entre segments : `/` et ses deux graphies encodées, décodées aussi avant la comparaison. */
    private const array SEPARATORS = ['/', '%2F', '%2f'];

    /** Chemins bruts soumis au routeur par la dernière simulation (remis à zéro à chaque simulation). */
    private int $cases = 0;

    /**
     * Méthodes jouées sur chaque chemin hors Basic Auth, quelles que soient celles que
     * déclare la route attendue : une autre route peut servir le même chemin pour une autre méthode.
     */
    private const array HTTP_METHODS = ['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'];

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
            self::assertInstanceOf(Route::class, $collection->get($expected), $path.' : la route « '.$expected.' » n\'existe pas.');
        }
        self::assertSame([], $this->servingOffences($collection, PreprodBasicAuthEscapes::SYMFONY_ROUTE_NAMES));
    }

    public function testAnExpectedRouteMovedToAnotherPathIsFlagged(): void
    {
        // Même nom, autre chemin : `/api/oauth/token` n'est plus servi par personne (404 sur
        // toute méthode). Un refus ne sert rien, mais il dit que la table ne décrit plus le routeur.
        $collection = new RouteCollection();
        $collection->add('oauth_token', new Route('/api/oauth/token-moved', methods: ['POST']));

        self::assertSame(
            ['/api/oauth/token (POST) : refusé, la route « oauth_token » ne le sert pas'],
            $this->servingOffences($collection, ['/api/oauth/token' => 'oauth_token']),
        );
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
        $collection->add('_mcp_endpoint_portfolio', new Route('/api/mcp'));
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

    public function testTheSimulationFlagsASingleDotSegmentInEveryGraphy(): void
    {
        $collection = new RouteCollection();
        // S4-1 : `/api/./mcp` est routé ici (`lang` vaut `.`) et nginx le lit `/api/mcp`.
        $collection->add('lang', new Route('/api/{lang}/mcp'));

        $offences = $this->normalizationOffences($collection)['lang'] ?? [];

        self::assertContains('/api/./mcp est routé ici mais nginx le lit /api/mcp', $offences);
        self::assertContains('/api/%2e/mcp est routé ici mais nginx le lit /api/mcp', $offences);
        self::assertContains('/api/%2E/mcp est routé ici mais nginx le lit /api/mcp', $offences);
    }

    public function testTheSimulationFlagsASingleDotSegmentBeforeAStaticSegment(): void
    {
        $collection = new RouteCollection();
        // S4-1 : `/api/./oauth/token`, la variable `a` vaut `.`.
        $collection->add('dotThenStatic', new Route('/api/{a}/oauth/{b}'));

        self::assertContains('/api/./oauth/token est routé ici mais nginx le lit /api/oauth/token', $this->normalizationOffences($collection)['dotThenStatic'] ?? []);
    }

    public function testTheSimulationFlagsASingleDotSegmentUnderWellKnown(): void
    {
        $collection = new RouteCollection();
        // S4-1 : la remontée est inutile, un `.` suffit, sous un répertoire hors `/api`.
        $collection->add('wellKnown', new Route('/.well-known/{a}/oauth-protected-resource/api/mcp'));

        self::assertContains('/.well-known/./oauth-protected-resource/api/mcp est routé ici mais nginx le lit /.well-known/oauth-protected-resource/api/mcp', $this->normalizationOffences($collection)['wellKnown'] ?? []);
    }

    public function testTheSimulationFlagsASingleDotSegmentBeforeAnOptionalFormat(): void
    {
        $collection = new RouteCollection();
        // S4-1 : `/api/./mcp`, `_format` omis.
        $collection->add('dotFormat', new Route('/api/{a}/mcp.{_format}', defaults: ['_format' => 'json']));

        self::assertContains('/api/./mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['dotFormat'] ?? []);
    }

    public function testTheSimulationFlagsAClimbInterleavedAfterAStaticSegment(): void
    {
        $collection = new RouteCollection();
        // S4-2 : `/api/x/../y/../mcp`, un `..` après le segment statique du milieu.
        $collection->add('staticMiddle', new Route('/api/{a}/{b}/y/{c}/{d}'));

        self::assertContains('/api/x/../y/../mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['staticMiddle'] ?? []);
    }

    public function testTheSimulationFlagsAnEmptySegmentThatARequirementAccepts(): void
    {
        $collection = new RouteCollection();
        // S4-3 : `[^/]*` accepte le segment vide, nginx fusionne `//`.
        $collection->add('empty', new Route('/api/{a}/mcp', requirements: ['a' => '[^/]*']));

        self::assertContains('/api//mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['empty'] ?? []);
    }

    public function testTheSimulationFlagsAWideRouteThatClimbsBackThroughItsOwnDirectory(): void
    {
        // La seule valeur fautive repose un segment du répertoire (`admin`) après un `..` :
        // sans les segments du répertoire dans l'alphabet d'une route large, rien ne la
        // construit, et la route passait pour sûre (S6-E).
        $collection = new RouteCollection();
        $collection->add('wideDir', new Route('/api/admin/{p}', requirements: ['p' => 'x|\.\./admin/\.\./mcp']));

        self::assertContains('/api/admin/../admin/../mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['wideDir'] ?? []);
    }

    public function testTheSimulationFlagsAWideRouteThatClimbsBackThroughAStaticPieceOfItsTemplate(): void
    {
        // La valeur fautive repose `z`, morceau statique du segment mixte `z{a}`, après un `..` :
        // aucun représentant ne vaut `z` (le gabarit rempli donne `zx`). Sans les morceaux
        // statiques dans l'alphabet d'une route large, la route passait pour sûre (S6-E).
        $collection = new RouteCollection();
        $collection->add('widePiece', new Route('/api/z{a}/{p}', requirements: ['a' => 'x', 'p' => 'x|\.\./z/\.\./mcp']));

        self::assertContains('/api/zx/../z/../mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['widePiece'] ?? []);
    }

    public function testTheSimulationFlagsAWideVariableAfterASingleDotSegment(): void
    {
        $collection = new RouteCollection();
        // `.+` absorbe `../mcp` ; `a` vaut `.`.
        $collection->add('wideTail', new Route('/api/{a}/z/{rest}', requirements: ['rest' => '.+']));

        self::assertContains('/api/./z/../mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['wideTail'] ?? []);
    }

    public function testTheSimulationFlagsAnEncodedSlashAfterASingleDotSegment(): void
    {
        $collection = new RouteCollection();
        // `%2F` décodé par les deux : `/api/.%2Fmcp` se lit `/api/./mcp`.
        $collection->add('encodedSlash', new Route('/api/{lang}/mcp'));

        self::assertContains('/api/.%2Fmcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['encodedSlash'] ?? []);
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

    public function testTheSimulationFailsClosedOnADotOrEmptySegmentOfARoutePath(): void
    {
        // nginx lit le chemin brut de ces routes comme un chemin échappé ; la simulation
        // n'élague pas un segment `.`, `..` ou vide du répertoire : elle échoue (S5-1).
        foreach ([
            'climbThenVariable' => '/api/x/../{a}',
            'climbThenMcp' => '/api/x/../mcp',
            'dotThenVariable' => '/api/./{a}',
            'wellKnownDot' => '/.well-known/./{a}',
            'emptySegment' => '/api//{a}',
            'emptyStaticSegment' => '/api//x',
            'emptyBeforeTrailingSlash' => '/api/x//',
            'trailingClimb' => '/api/{a}/..',
        ] as $name => $path) {
            $collection = new RouteCollection();
            $collection->add($name, new Route($path));
            try {
                $this->normalizationOffences($collection);
            } catch (AssertionFailedError $failure) {
                self::assertStringContainsString($name, $failure->getMessage());
                self::assertStringContainsString('relecture', $failure->getMessage());

                continue;
            }
            self::fail($name.' ('.$path.') : un segment `.`, `..` ou vide dans le chemin d\'une route doit faire échouer la simulation.');
        }
    }

    public function testTheRootAndATrailingSlashAreSimulatedNotRefused(): void
    {
        // `/` s'éclate en un seul segment vide, `/api/things/` finit par un segment vide :
        // ni l'un ni l'autre n'est un segment vide INTERNE, que nginx fusionnerait. Les
        // refuser faisait échouer le garde sur une route ordinaire, avec un message faux.
        foreach ([
            'root' => '/',
            'trailingSlash' => '/api/things/',
            'variableThenTrailingSlash' => '/api/{a}/',
        ] as $name => $path) {
            $collection = new RouteCollection();
            $collection->add($name, new Route($path));

            self::assertSame([], $this->normalizationOffences($collection), $name.' ('.$path.')');
            self::assertGreaterThan(0, $this->cases, $name.' ('.$path.') : aucun chemin brut simulé.');
        }
    }

    public function testTheSimulationFailsClearlyOnAPercentInARoutePath(): void
    {
        $collection = new RouteCollection();
        $collection->add('percent', new Route('/api/x%2F{a}'));

        try {
            $this->normalizationOffences($collection);
        } catch (AssertionFailedError $failure) {
            self::assertStringContainsString('percent', $failure->getMessage());
            self::assertStringContainsString('« % »', $failure->getMessage());
            self::assertStringContainsString('relecture', $failure->getMessage());

            return;
        }
        self::fail('Un `%` dans le chemin d\'une route doit faire échouer la simulation, avec un message qui le nomme.');
    }

    public function testAnotherRouteOnTheSamePathWithAnotherMethodIsFlagged(): void
    {
        $collection = new RouteCollection();
        $collection->add('oauth_token', new Route('/api/oauth/token', methods: ['POST']));
        $collection->add('evil_same_path', new Route('/api/oauth/token', methods: ['GET']));

        $served = $this->pathsServedByAnotherRoute($collection, ['/api/oauth/token' => 'oauth_token']);
        // HEAD est servi par la route GET (comportement d'UrlMatcher) : les deux sont signalés.
        self::assertSame([
            '/api/oauth/token (GET) : servi par « evil_same_path » et non par « oauth_token »',
            '/api/oauth/token (HEAD) : servi par « evil_same_path » et non par « oauth_token »',
        ], $served);

        // Et la simulation ne saute plus le chemin d'une route qui n'est pas la route attendue.
        $offences = $this->normalizationOffences($collection);
        self::assertArrayHasKey('evil_same_path', $offences);
        self::assertArrayNotHasKey('oauth_token', $offences);
    }

    public function testEveryHttpMethodIsPlayedWhateverTheExpectedRouteDeclares(): void
    {
        $collection = new RouteCollection();
        $collection->add('oauth_token', new Route('/api/oauth/token', methods: ['POST']));
        $collection->add('evil_options', new Route('/api/oauth/token', methods: ['OPTIONS']));
        $collection->add('evil_head', new Route('/api/oauth/token', methods: ['HEAD']));

        $served = $this->pathsServedByAnotherRoute($collection, ['/api/oauth/token' => 'oauth_token']);

        self::assertContains('/api/oauth/token (OPTIONS) : servi par « evil_options » et non par « oauth_token »', $served);
        self::assertContains('/api/oauth/token (HEAD) : servi par « evil_head » et non par « oauth_token »', $served);
    }

    public function testAMethodOutsideHttpMethodsDeclaredByARouteIsPlayedToo(): void
    {
        // `QUERY` ou `PROPFIND` ne sont pas dans HTTP_METHODS : une route qui les déclare sur
        // le même chemin le servirait sans être jouée. Les méthodes déclarées s'ajoutent à la liste.
        $collection = new RouteCollection();
        $collection->add('oauth_token', new Route('/api/oauth/token', methods: ['POST']));
        $collection->add('evil_query', new Route('/api/oauth/token', methods: ['QUERY']));
        $collection->add('evil_propfind', new Route('/api/oauth/token', methods: ['PROPFIND']));

        $served = $this->servingOffences($collection, ['/api/oauth/token' => 'oauth_token']);

        self::assertContains('/api/oauth/token (QUERY) : servi par « evil_query » et non par « oauth_token »', $served);
        self::assertContains('/api/oauth/token (PROPFIND) : servi par « evil_propfind » et non par « oauth_token »', $served);
    }

    public function testTheSimulationFlagsTheIndexPhpClimbThatSymfonyReadsAsARootClimb(): void
    {
        // `Request::prepareBaseUrl` retire `/index.php` : pour `/index.php/../api/mcp`, nginx
        // lit `/api/mcp` (sorti de la Basic Auth) et Symfony route `/../api/mcp`. Seule la
        // bascule à la racine de `nginxNormalize` (`..` sous la racine reste à la racine)
        // fait lire `/../api/mcp` comme `/api/mcp` : elle est NÉCESSAIRE pour voir ce vecteur.
        self::assertSame('/api/mcp', PreprodBasicAuthEscapes::nginxNormalize('/index.php/../api/mcp'));
        self::assertSame('/api/mcp', PreprodBasicAuthEscapes::nginxNormalize('/../api/mcp'));

        $collection = new RouteCollection();
        $collection->add('rootVariable', new Route('/{a}/api/mcp'));

        self::assertContains('/../api/mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['rootVariable'] ?? []);
    }

    public function testTheSimulationFlagsAMixedSegmentThatOnlyTheFilledTemplateReaches(): void
    {
        $collection = new RouteCollection();
        // `/api/v1/../mcp` : le segment `v1` n'existe que comme gabarit rempli (`v{n}` avec n = 1),
        // ni valeur de variable, ni morceau statique, ni segment du chemin visé.
        $collection->add('mixed', new Route('/api/v{n}/{b}/{c}', requirements: ['n' => '\d+']));

        self::assertContains('/api/v1/../mcp est routé ici mais nginx le lit /api/mcp', $this->normalizationOffences($collection)['mixed'] ?? []);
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

    /**
     * Les deux moitiés de « servi par sa route » : aucune autre route ne sert le
     * chemin (toute méthode), et la route attendue le sert bien pour chacune de
     * ses méthodes déclarées.
     *
     * @param array<string, string> $expected chemin => nom de la route attendue
     *
     * @return list<string>
     */
    private function servingOffences(RouteCollection $collection, array $expected): array
    {
        return [...$this->pathsServedByAnotherRoute($collection, $expected), ...$this->pathsRefusedToTheirRoute($collection, $expected)];
    }

    /**
     * Chaque chemin de $expected est-il servi par sa route pour chacune des
     * méthodes qu'elle déclare (GET si aucune) ? Sans cette moitié, un 404 sur
     * toute méthode passait pour sûr : la route attendue changée de chemin sous
     * le même nom, la table de `PreprodBasicAuthEscapes` ne décrivait plus le
     * routeur et le garde restait vert. Une AUTRE route qui sert le chemin est
     * signalée par `pathsServedByAnotherRoute`, pas ici.
     *
     * @param array<string, string> $expected chemin => nom de la route attendue
     *
     * @return list<string>
     */
    private function pathsRefusedToTheirRoute(RouteCollection $collection, array $expected): array
    {
        $offences = [];
        foreach ($expected as $path => $name) {
            $route = $collection->get($name);
            if (!$route instanceof Route) {
                $offences[] = \sprintf('%s : la route « %s » n\'existe pas', $path, $name);

                continue;
            }
            foreach ([] === $route->getMethods() ? ['GET'] : $route->getMethods() as $method) {
                try {
                    new UrlMatcher($collection, new RequestContext('', $method, self::PREPROD_HOST, 'https'))->match($path);
                } catch (MethodNotAllowedException|ResourceNotFoundException) {
                    $offences[] = \sprintf('%s (%s) : refusé, la route « %s » ne le sert pas', $path, $method, $name);
                }
            }
        }

        return $offences;
    }

    /**
     * Chaque chemin de $expected est-il servi par sa route, et par elle seule ?
     * Chaque chemin est joué avec TOUTES les méthodes de HTTP_METHODS et toutes
     * celles qu'une route de la collection déclare (`QUERY`, `PROPFIND`…), pas
     * seulement celles de la route attendue : une autre route sur le même chemin
     * avec une autre méthode servirait ce chemin sans que la route attendue le voie.
     * Un refus (méthode, absence) n'est pas une faute ICI, seule une AUTRE route
     * l'est : que la route attendue serve ses propres méthodes, c'est
     * `pathsRefusedToTheirRoute` qui l'exige.
     *
     * @param array<string, string> $expected chemin => nom de la route attendue
     *
     * @return list<string>
     */
    private function pathsServedByAnotherRoute(RouteCollection $collection, array $expected): array
    {
        $methods = self::HTTP_METHODS;
        foreach ($collection->all() as $route) {
            $methods = [...$methods, ...$route->getMethods()];
        }
        $offences = [];
        foreach ($expected as $path => $name) {
            foreach (array_unique($methods) as $method) {
                try {
                    $match = new UrlMatcher($collection, new RequestContext('', $method, self::PREPROD_HOST, 'https'))->match($path);
                } catch (MethodNotAllowedException|ResourceNotFoundException) {
                    continue; // un refus : jugé par pathsRefusedToTheirRoute
                }
                if ($name !== $match['_route']) {
                    $offences[] = \sprintf('%s (%s) : servi par « %s » et non par « %s »', $path, $method, $match['_route'], $name);
                }
            }
        }

        return $offences;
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
     * Recherche exhaustive bornée : pour chaque route R et chaque chemin E hors
     * Basic Auth (autre que le chemin même de R), tous les chemins bruts que nginx
     * lit E, sous la borne de `rawPathsReadAs`, et que R reconnaît seule. Une
     * variable à défaut omise, un segment `.` ou vide, un `..` intercalé après un
     * segment statique, une route qui capte E brut sont vus comme les autres.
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
                // Le chemin même de la route est sauté pour la route attendue seulement : c'est
                // elle qui le sert. Une AUTRE route sur ce chemin (autre méthode) est examinée.
                // `/healthz` n'a pas de route Symfony attendue : sémantique inchangée, sauté.
                $expected = PreprodBasicAuthEscapes::SYMFONY_ROUTE_NAMES[$escaped] ?? null;
                if ($escaped === $route->getPath() && (null === $expected || $expected === $name)) {
                    continue;
                }
                foreach ($this->rawPathsReadAs($name, $route, $matcher, $escaped) as $raw) {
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
     * Les morceaux statiques des segments du gabarit : un segment sans variable
     * entier, ou ce qui entoure les variables d'un segment mixte (`v` de `v{n}`).
     *
     * @param list<string> $segments
     *
     * @return list<string>
     */
    private function staticPieces(array $segments): array
    {
        $pieces = [];
        foreach ($segments as $segment) {
            $split = preg_split('/\{!?\w+\}/', $segment);
            self::assertIsArray($split, 'Segment « '.$segment.' » illisible : ses morceaux statiques ne se découpent pas.');
            foreach ($split as $piece) {
                if ('' !== $piece) {
                    $pieces[] = $piece;
                }
            }
        }

        return $pieces;
    }

    /**
     * Les chemins bruts que nginx normalise en $escaped et que la route pourrait
     * reconnaître : recherche en profondeur EXHAUSTIVE sous une borne écrite.
     *
     * Chemins décodés. nginx et `UrlMatcher` décodent tout `%XX` une seule fois,
     * puis décident sur le même chemin décodé D : nginx le normalise, `UrlMatcher`
     * le compare au gabarit. Deux chemins bruts de même D sont donc fautifs
     * ensemble ou pas du tout, et la recherche porte sur D. Chaque D trouvé est
     * ensuite décliné en graphies uniformes : chaque `.` en `.`, `%2e` ou `%2E`
     * (SINGLE_DOT_FORMS), chaque `..` en DOT_FORMS, chaque séparateur après le
     * répertoire en `/`, `%2F` ou `%2f`. Le vrai `UrlMatcher` les juge une à une :
     * l'équivalence est vérifiée, pas supposée. Non énumérées : les graphies mêlées
     * dans un même chemin (`%2e./..%2F`), qui ont le même D, donc le même verdict.
     *
     * Alphabet. Pour nginx, un segment de D est vide (fusionné), `.` (ignoré),
     * `..` (dépile) ou ordinaire. Un segment ordinaire est soit conservé, et il vaut
     * alors le segment de $escaped à sa place, soit dépilé, et sa valeur ne compte
     * plus pour nginx. Un D fautif reste fautif si l'on remplace chaque segment
     * ordinaire dépilé par un représentant que la route accepte au même endroit :
     * la valeur de sa variable (la première de VALUE_CANDIDATES que son exigence
     * accepte) ou le segment du gabarit rempli de ces valeurs. L'alphabet est donc :
     *  - le segment vide, `.`, `..` ;
     *  - ces représentants ;
     *  - les segments de $escaped ;
     *  - pour une route large seulement, les segments du répertoire statique et
     *    les morceaux statiques du gabarit (`staticPieces`).
     * Le gabarit rempli est soumis à la route. S'il n'est pas reconnu, le
     * représentant ne prouve rien et le test échoue (relecture).
     *
     * Borne, route étroite (chaque exigence est absente, donc `[^/]+` par défaut,
     * ou admise, donc refuse « / »). Chaque segment du gabarit après le
     * répertoire statique reconnaît exactement un segment de D (le vide compris,
     * si l'exigence l'accepte) ; un segment statique ne reconnaît que lui-même. D a
     * donc au plus n segments après le répertoire : n segments du gabarit, moins
     * si des variables finales à défaut sont omises. La recherche essaie toutes
     * les longueurs de 1 à n. À chaque position, elle essaie tout l'alphabet, ou
     * le seul segment statique. Elle est exhaustive pour la route.
     *
     * Borne, route large (une exigence hors liste, qui pourrait accepter « / » ;
     * jamais une route réelle, `testEveryRequirementOfTheBackendIsReviewed` la
     * refuse). Longueur au plus n + segments de $escaped + profondeur du
     * répertoire, tout l'alphabet à chaque position. La recherche est exhaustive
     * sur l'alphabet sous cette borne, sans la preuve du représentant : une
     * valeur fautive peut reposer un segment du répertoire après un `..`
     * (`/api/admin/{p}` acceptant `../admin/../mcp`) ou un morceau statique du
     * gabarit (`z` de `z{a}`), qu'aucun représentant ne construit ; d'où ces
     * deux sources dans l'alphabet. Toute autre lettre dont une telle valeur
     * aurait besoin échappe à la recherche : c'est pourquoi une route large
     * réelle est refusée en amont.
     *
     * Au-delà de MAX_TEMPLATE_SEGMENTS, le test échoue (relecture) : la recherche
     * n'est jamais réduite en silence.
     *
     * Élagage, sûr. Hors dernier segment, nginx traite le vide et `.` comme rien,
     * `..` comme un dépilement (jamais sous la racine) et un segment ordinaire
     * comme un empilement. Le dernier segment d'un chemin lu $escaped est
     * ordinaire, puisque $escaped ne finit pas par « / ». Pour passer de la pile P
     * à celle de $escaped (préfixe commun de longueur c), il faut au moins |P| − c
     * dépilements et |$escaped| − c empilements. Une branche dont les positions
     * restantes n'y suffisent pas est coupée. C'est un minorant : aucun chemin qui
     * atteint $escaped n'est coupé. Chaque feuille est vérifiée par
     * `nginxNormalize` lui-même.
     *
     * @return list<string>
     */
    private function rawPathsReadAs(string $name, Route $route, UrlMatcher $matcher, string $escaped): array
    {
        [$directory, $segments] = $this->staticDirectoryAndSegments($route);
        if (\count($segments) > self::MAX_TEMPLATE_SEGMENTS) {
            self::fail(\sprintf('La route « %s » a %d segments après son répertoire statique (borne %d) : la simulation ne couvre pas cette profondeur, relecture et borne à revoir.', $name, \count($segments), self::MAX_TEMPLATE_SEGMENTS));
        }

        $values = $this->representativeValues($name, $route);
        $filled = array_map(static fn (string $segment): string => (string) preg_replace_callback('/\{!?(\w+)\}/', static fn (array $match): string => $values[$match[1]] ?? $match[0], $segment), $segments);
        if (!$this->routeAccepts($name, $matcher, $directory.implode('/', $filled))) {
            self::fail(\sprintf('La route « %s » ne reconnaît pas son gabarit rempli « %s » : ses représentants ne prouvent rien, relecture.', $name, $directory.implode('/', $filled)));
        }

        $escapedSegments = explode('/', trim($escaped, '/'));
        $directorySegments = '/' === $directory ? [] : explode('/', trim($directory, '/'));
        $alphabet = ['', '.', '..', ...array_values($values), ...$filled, ...$escapedSegments];
        $narrow = $this->isNarrow($route);
        if (!$narrow) {
            // Route large : sans la preuve du représentant, une valeur fautive peut reposer
            // un segment du répertoire après un `..` (`/api/admin/{p}` acceptant
            // `../admin/../mcp`) ou un morceau statique du gabarit (`v` de `{a}v`), qu'aucun
            // représentant ne construit. Les deux entrent dans l'alphabet (S6-E). Une route
            // étroite n'en a pas besoin : chaque segment ordinaire dépilé vaut son représentant.
            $alphabet = [...$alphabet, ...$directorySegments, ...$this->staticPieces($segments)];
        }
        $alphabet = array_values(array_unique($alphabet));

        // Route étroite : une position par segment du gabarit, un segment statique
        // n'admet que lui-même. Route large : la borne longue, tout l'alphabet.
        $choices = $narrow
            ? array_map(static fn (string $segment): array => str_contains($segment, '{') ? $alphabet : [$segment], $segments)
            : array_fill(0, \count($segments) + \count($escapedSegments) + \count($directorySegments), $alphabet);

        $found = [];
        $this->walk($directory, $escaped, $choices, $escapedSegments, [], $directorySegments, $found);

        $raws = [];
        // E brut et ses graphies encodées : une route peut le capter elle-même.
        foreach (self::SEPARATORS as $separator) {
            $raws['/'.implode($separator, $escapedSegments)] = true;
        }
        $raws[implode('', array_map(static fn (string $char): string => '%'.strtoupper(bin2hex($char)), str_split($escaped)))] = true;

        foreach ($found as $parts) {
            foreach (self::SINGLE_DOT_FORMS as $single) {
                foreach (self::DOT_FORMS as $double) {
                    $spelled = array_map(static fn (string $part): string => match ($part) {
                        '.' => $single,
                        '..' => $double,
                        default => $part,
                    }, $parts);
                    foreach (self::SEPARATORS as $separator) {
                        $raws[$directory.implode($separator, $spelled)] = true;
                    }
                }
            }
        }

        // Garde-fou : une graphie qui ne se normaliserait pas en E ne prouverait rien.
        return array_values(array_filter(array_map(strval(...), array_keys($raws)), static fn (string $raw): bool => PreprodBasicAuthEscapes::nginxNormalize($raw) === $escaped));
    }

    /**
     * Un pas de la recherche : chaque chemin décodé (segments après le répertoire)
     * que nginx lit $escaped est ajouté à $found ; la branche est prolongée de
     * chaque segment permis à la position suivante, sauf si les positions restantes
     * ne peuvent plus mener la pile de nginx à $target (voir `rawPathsReadAs`).
     *
     * @param list<list<string>> $choices segments permis, position par position
     * @param list<string>       $target  segments de $escaped
     * @param list<string>       $parts   segments déjà posés
     * @param list<string>       $stack   pile de nginx après $parts, racine exclue
     * @param list<list<string>> $found
     */
    private function walk(string $directory, string $escaped, array $choices, array $target, array $parts, array $stack, array &$found): void
    {
        if ([] !== $parts && PreprodBasicAuthEscapes::nginxNormalize($directory.implode('/', $parts)) === $escaped) {
            $found[] = $parts;
        }
        $position = \count($parts);
        if (!\array_key_exists($position, $choices)) {
            return;
        }

        $remaining = \count($choices) - $position - 1;
        foreach ($choices[$position] as $segment) {
            $next = $stack;
            if ('..' === $segment) {
                array_pop($next);
            } elseif ('' !== $segment && '.' !== $segment) {
                $next[] = $segment;
            }
            if ($this->stepsToReach($next, $target) <= $remaining) {
                $this->walk($directory, $escaped, $choices, $target, [...$parts, $segment], $next, $found);
            }
        }
    }

    /**
     * Minorant du nombre de segments qui mènent la pile $stack à $target : dépiler
     * jusqu'à leur préfixe commun, puis empiler le reste de $target.
     *
     * @param list<string> $stack
     * @param list<string> $target
     */
    private function stepsToReach(array $stack, array $target): int
    {
        $common = 0;
        while ($common < \count($stack) && $common < \count($target) && $stack[$common] === $target[$common]) {
            ++$common;
        }

        return \count($stack) - $common + \count($target) - $common;
    }

    /**
     * Le représentant de chaque variable : la première valeur de VALUE_CANDIDATES
     * que son exigence accepte (`[^/]+` par défaut). Aucune : le test échoue.
     *
     * @return array<string, string>
     */
    private function representativeValues(string $name, Route $route): array
    {
        $values = [];
        foreach ($this->pathVariables($route) as $variable) {
            $requirement = $route->getRequirement($variable) ?? '[^/]+';
            foreach (self::VALUE_CANDIDATES as $candidate) {
                if ($this->requirementMatches($requirement, $candidate)) {
                    $values[$variable] = $candidate;

                    continue 2;
                }
            }
            self::fail(\sprintf('La variable « %s » de la route « %s » n\'accepte aucune valeur candidate (%s) : relecture.', $variable, $name, implode(', ', self::VALUE_CANDIDATES)));
        }

        return $values;
    }

    /**
     * Noms des variables du chemin de la route, tels que `RouteCompiler` les lit
     * (sans `!`).
     *
     * @return list<string>
     */
    private function pathVariables(Route $route): array
    {
        return array_values(array_filter($route->compile()->getPathVariables(), \is_string(...)));
    }

    /**
     * Route étroite : chaque variable a l'exigence par défaut, qui refuse « / »,
     * ou une exigence admise, qui le refuse aussi (`testAdmittedRequirementsRefuseASlash`).
     */
    private function isNarrow(Route $route): bool
    {
        foreach ($this->pathVariables($route) as $variable) {
            $requirement = $route->getRequirement($variable);
            if (null !== $requirement && !\in_array($requirement, self::ADMITTED_REQUIREMENTS, true)) {
                return false;
            }
        }

        return true;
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
        // Un segment `.`, `..` ou vide INTERNE du chemin n'est pas simulé (la recherche part
        // d'une pile propre) : nginx le lit, lui, comme un chemin déjà normalisé. Échec fermé.
        // Le segment vide FINAL n'en est pas un : c'est la racine `/` ou la barre finale de
        // `/api/things/`, que nginx garde telle quelle et que la recherche joue (S6-G).
        $pathSegments = explode('/', substr($route->getPath(), 1));
        if ('' === array_last($pathSegments)) {
            array_pop($pathSegments);
        }
        foreach ($pathSegments as $segment) {
            if (\in_array($segment, ['', '.', '..'], true)) {
                self::fail(\sprintf('La route « %s » a un segment `.`, `..` ou vide interne dans son chemin « %s » : la simulation ne le joue pas, relecture.', $name, $route->getPath()));
            }
        }
        if (str_contains($route->getPath(), '%')) {
            self::fail(\sprintf('La route « %s » contient « %% » dans son chemin « %s » : la simulation compare des chemins décodés, relecture.', $name, $route->getPath()));
        }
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
