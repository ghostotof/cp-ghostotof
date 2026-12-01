<?php

declare(strict_types=1);

namespace App\Tests\Security\Authentication\Infrastructure\Security;

use ReflectionProperty;
use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;
use Symfony\Component\Security\Http\Authentication\AuthenticatorManager;
use Symfony\Component\Security\Http\Authentication\ExposeSecurityLevel;

/**
 * Épingle `security.expose_security_errors` à `none` sur chaque firewall (#732).
 *
 * Le JWT d'un compte supprimé et celui d'un autre compte répondent tous deux
 * `Invalid credentials.` : aucun oracle « ce nom existe de nouveau ». Le test
 * d'indiscernabilité de SessionBeforePasswordChangeTest ne le garde pas seul : il
 * reste vert sous `account_status`, qui masque encore la `UserNotFoundException`,
 * mais rendrait à tout refus d'état du compte (`AccountStatusException`) son propre
 * message. Seul `none` masque les deux. La valeur est lue sur l'AuthenticatorManager
 * de chaque firewall, là où Symfony la consulte, et non dans la configuration
 * déclarée : un défaut changé par une montée de Symfony y serait vu aussi.
 *
 * Les firewalls viennent du paramètre `security.firewalls`, jamais d'une liste
 * écrite ici : un firewall ajouté demain est jugé le jour où il l'est. SecurityBundle
 * crée un AuthenticatorManager pour chacun, ceux qui n'ont aucun authentificateur
 * compris (`oauth`, les deux documents de métadonnées) : la valeur y est la même,
 * et un authentificateur qu'on leur ajouterait la lirait. Seul un firewall
 * `security: false` n'en a pas ; il n'en existe aucun aujourd'hui, et le premier fera
 * échouer ce test au lieu d'être sauté en silence.
 *
 * La lecture passe par une propriété privée de Symfony : si une montée la renomme,
 * la ReflectionException rend ce test rouge. Retrouver où Symfony range la valeur,
 * ne jamais supprimer le test.
 */
final class ExposeSecurityErrorsIsPinnedTest extends KernelTestCase
{
    /** Les firewalls qui doivent au moins être présents : la lecture du paramètre n'est pas vide par accident. */
    private const array EXPECTED_AT_LEAST = ['api', 'login', 'mcp', 'oauth'];

    public function testEveryFirewallMasksEveryAuthenticationFailureCause(): void
    {
        self::bootKernel();
        $container = self::getContainer();
        $firewalls = $container->getParameter('security.firewalls');

        foreach (self::EXPECTED_AT_LEAST as $expected) {
            self::assertContains($expected, $firewalls, \sprintf('Le firewall `%s` n\'est plus déclaré : relire ce test avant de retirer son nom.', $expected));
        }

        foreach ($firewalls as $firewall) {
            $managerId = 'security.authenticator.manager.'.$firewall;
            self::assertTrue($container->has($managerId), \sprintf('Le firewall `%s` n\'a pas d\'AuthenticatorManager (`security: false` ?) : décider ici, avec sa raison, s\'il est hors du périmètre (#732).', $firewall));

            $manager = $container->get($managerId);
            self::assertInstanceOf(AuthenticatorManager::class, $manager);
            $level = new ReflectionProperty(AuthenticatorManager::class, 'exposeSecurityErrors')->getValue($manager);

            self::assertSame(ExposeSecurityLevel::None, $level, \sprintf('Le firewall `%s` laisse voir la cause d\'un échec d\'authentification : `security.expose_security_errors` doit valoir `none` (#732).', $firewall));
        }
    }
}
