<?php

declare(strict_types=1);

namespace App\Tests\Security\Authentication\Infrastructure\Security;

use App\Security\Authentication\Infrastructure\Security\SessionBeforePasswordChangeRefusalListener;
use App\Security\Authentication\Infrastructure\Security\SessionOfAnotherAccountRefusalListener;
use PHPUnit\Framework\Attributes\DataProvider;
use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;
use Symfony\Component\EventDispatcher\EventDispatcherInterface;
use Symfony\Component\Security\Http\Event\CheckPassportEvent;
use Symfony\Component\Security\Http\EventListener\UserCheckerListener;

/**
 * Où vit le refus d'un JWT obtenu par un autre compte (#732) : sur le firewall
 * `api` — le seul qui lit le cookie `BEARER` —, après le chargement du compte
 * (UserCheckerListener, 256) et juste avant le jugement de la version des
 * identifiants (128), qui n'a pas de sens sur un autre compte ; nulle part ailleurs.
 */
final class SessionOfAnotherAccountRefusalListenerRegistrationTest extends KernelTestCase
{
    public function testItIsRegisteredOnTheApiFirewallRightBeforeTheCredentialsVersionJudgement(): void
    {
        $priorities = $this->prioritiesOf('api');

        self::assertArrayHasKey(SessionOfAnotherAccountRefusalListener::class, $priorities, 'Le refus n\'est pas inscrit sur le firewall `api`.');
        self::assertSame(129, $priorities[SessionOfAnotherAccountRefusalListener::class]);
        self::assertLessThan($priorities[UserCheckerListener::class], $priorities[SessionOfAnotherAccountRefusalListener::class], 'Le refus passe après UserCheckerListener, qui charge le compte.');
        self::assertGreaterThan($priorities[SessionBeforePasswordChangeRefusalListener::class], $priorities[SessionOfAnotherAccountRefusalListener::class], 'Le refus passe avant le jugement de la version.');
    }

    /** @return iterable<string, array{string}> */
    public static function otherFirewalls(): iterable
    {
        yield 'login' => ['login'];
        yield 'mcp' => ['mcp'];
        yield 'oauth' => ['oauth'];
    }

    #[DataProvider('otherFirewalls')]
    public function testItIsNotRegisteredOnAnyOtherFirewall(string $firewall): void
    {
        self::assertArrayNotHasKey(SessionOfAnotherAccountRefusalListener::class, $this->prioritiesOf($firewall), \sprintf('Le refus est inscrit sur le firewall `%s`.', $firewall));
    }

    /** @return array<class-string, int|null> */
    private function prioritiesOf(string $firewall): array
    {
        self::bootKernel();
        $dispatcher = self::getContainer()->get('security.event_dispatcher.'.$firewall);
        self::assertInstanceOf(EventDispatcherInterface::class, $dispatcher);

        $priorities = [];
        foreach ($dispatcher->getListeners(CheckPassportEvent::class) as $listener) {
            $target = \is_array($listener) ? $listener[0] : $listener;
            if (\is_object($target)) {
                $priorities[$target::class] = $dispatcher->getListenerPriority(CheckPassportEvent::class, $listener);
            }
        }

        return $priorities;
    }
}
