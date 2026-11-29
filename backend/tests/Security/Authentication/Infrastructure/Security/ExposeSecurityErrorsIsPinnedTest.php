<?php

declare(strict_types=1);

namespace App\Tests\Security\Authentication\Infrastructure\Security;

use PHPUnit\Framework\Attributes\DataProvider;
use ReflectionProperty;
use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;
use Symfony\Component\Security\Http\Authentication\AuthenticatorManager;
use Symfony\Component\Security\Http\Authentication\ExposeSecurityLevel;

/**
 * Épingle `security.expose_security_errors` à `none` sur chaque firewall qui
 * authentifie (#732).
 *
 * Le JWT d'un compte supprimé et celui d'un autre compte répondent tous deux
 * `Invalid credentials.` : aucun oracle « ce nom existe de nouveau ». Le test
 * d'indiscernabilité de SessionBeforePasswordChangeTest ne le garde pas seul : il
 * reste vert sous `account_status`, qui masque encore la `UserNotFoundException`,
 * mais rendrait à tout refus d'état du compte (`AccountStatusException`) son propre
 * message. Seul `none` masque les deux. La valeur est lue sur l'AuthenticatorManager
 * de chaque firewall, là où Symfony la consulte, et non dans la configuration
 * déclarée : un défaut changé par une montée de Symfony y serait vu aussi.
 */
final class ExposeSecurityErrorsIsPinnedTest extends KernelTestCase
{
    /** @return iterable<string, array{string}> */
    public static function authenticatingFirewalls(): iterable
    {
        yield 'api' => ['api'];
        yield 'login' => ['login'];
        yield 'mcp' => ['mcp'];
        yield 'oauth' => ['oauth'];
    }

    #[DataProvider('authenticatingFirewalls')]
    public function testTheFirewallMasksEveryAuthenticationFailureCause(string $firewall): void
    {
        self::bootKernel();
        $manager = self::getContainer()->get('security.authenticator.manager.'.$firewall);
        self::assertInstanceOf(AuthenticatorManager::class, $manager);

        $level = new ReflectionProperty(AuthenticatorManager::class, 'exposeSecurityErrors')->getValue($manager);

        self::assertSame(ExposeSecurityLevel::None, $level, \sprintf('Le firewall `%s` laisse voir la cause d\'un échec d\'authentification : `security.expose_security_errors` doit valoir `none` (#732).', $firewall));
    }
}
