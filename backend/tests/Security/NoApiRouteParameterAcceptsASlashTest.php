<?php

declare(strict_types=1);

namespace App\Tests\Security;

use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;
use Symfony\Component\Routing\Route;
use Symfony\Component\Routing\RouteCollection;

/**
 * Garde C3 de l'audit de sécurité (#653) : aucun paramètre d'une route `/api`
 * n'accepte un `/`.
 *
 * ingress-nginx normalise le chemin (`%2F`, `//`, `..`) avant de choisir la
 * `location` qui s'applique (donc, en préprod, l'Ingress avec ou sans Basic
 * Auth), puis transmet l'URI BRUTE au backend. Symfony route sur cette URI
 * brute, sans résoudre `..`. Tant qu'aucun paramètre ne peut contenir un `/`,
 * les deux lectures du chemin s'accordent. Dès qu'un paramètre l'accepte
 * (`.+`, `.*`, `[^?]+`…), `/api/backoffice/x/..%2F..%2Fmcp` pourrait être
 * classé par nginx sur un chemin sans Basic Auth et routé par Symfony vers
 * une route protégée : la Basic Auth de préprod serait contournée.
 *
 * Un paramètre sans exigence vaut `[^/]+` (défaut de Symfony) : accepté.
 */
final class NoApiRouteParameterAcceptsASlashTest extends KernelTestCase
{
    /** Valeurs d'essai : toute exigence qui en reconnaît une accepte un `/`. */
    private const array SLASH_PROBES = ['a/b', '1/1', '/'];

    public function testNoApiRouteRequirementAcceptsASlash(): void
    {
        self::bootKernel();
        $router = self::getContainer()->get('router');
        $collection = $router->getRouteCollection();

        self::assertSame([], $this->offences($collection), 'Une exigence de paramètre d\'une route /api accepte un « / » (C3) : nginx et Symfony liraient le chemin différemment.');
    }

    public function testTheGuardSeesApiRoutesWithRequirements(): void
    {
        self::bootKernel();
        $router = self::getContainer()->get('router');

        $checked = 0;
        foreach ($router->getRouteCollection() as $route) {
            if (str_starts_with($route->getPath(), '/api') && [] !== $route->getRequirements()) {
                ++$checked;
            }
        }

        self::assertGreaterThan(0, $checked, 'Aucune exigence lue : le garde ne verrait rien.');
    }

    public function testTheGuardFlagsRequirementsThatAcceptASlash(): void
    {
        $collection = new RouteCollection();
        $collection->add('greedy', new Route('/api/x/{rest}', requirements: ['rest' => '.+']));
        $collection->add('greedyInline', new Route('/api/y/{rest<[^?]*>}'));
        $collection->add('structured', new Route('/api/z/{a}/{b}', requirements: ['a' => '\d+/\d+']));
        $collection->add('strict', new Route('/api/ok/{id}', requirements: ['id' => '[0-9a-f-]{36}']));
        $collection->add('default', new Route('/api/default/{name}'));
        $collection->add('elsewhere', new Route('/other/{rest}', requirements: ['rest' => '.+']));

        self::assertSame(['greedy' => ['rest'], 'greedyInline' => ['rest'], 'structured' => ['a']], $this->offences($collection));
    }

    /**
     * @return array<string, list<string>> les paramètres fautifs, par nom de route `/api`
     */
    private function offences(RouteCollection $collection): array
    {
        $offences = [];
        foreach ($collection as $name => $route) {
            if (!str_starts_with($route->getPath(), '/api')) {
                continue;
            }
            foreach ($route->getRequirements() as $parameter => $requirement) {
                // Un `#` de l'exigence fermerait le délimiteur : on l'échappe.
                $pattern = '#^(?:'.str_replace('#', '\#', \is_string($requirement) ? $requirement : '').')$#u';
                foreach (self::SLASH_PROBES as $probe) {
                    if (1 === preg_match($pattern, $probe)) {
                        $offences[$name][] = (string) $parameter;
                        break;
                    }
                }
            }
        }

        return $offences;
    }
}
