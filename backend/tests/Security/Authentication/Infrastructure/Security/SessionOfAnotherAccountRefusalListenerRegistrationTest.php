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
use Symfony\Component\Security\Http\EventListener\UserProviderListener;

/**
 * Où vit le refus d'un JWT obtenu par un autre compte (#732) : sur le firewall
 * `api` — le seul qui lit le cookie `BEARER` —, **avant** le contrôle d'état du
 * compte (UserCheckerListener, 256) et le jugement de la version des identifiants
 * (128), sous le chargeur de compte que UserProviderListener (1024) pose ; nulle
 * part ailleurs. L'ordre compte : un contrôle d'état qui parlerait d'un compte avant
 * qu'on sache que le jeton est le sien ferait un oracle.
 */
final class SessionOfAnotherAccountRefusalListenerRegistrationTest extends KernelTestCase
{
    public function testItIsRegisteredOnTheApiFirewallAtPriority300(): void
    {
        $priorities = $this->prioritiesOf('api');

        self::assertArrayHasKey(SessionOfAnotherAccountRefusalListener::class, $priorities, 'Le refus n\'est pas inscrit sur le firewall `api`.');
        self::assertSame(300, $priorities[SessionOfAnotherAccountRefusalListener::class]);
    }

    /**
     * L'ordre lu sur le **vrai** répartiteur du firewall, pas sur les constantes : le
     * refus d'identité passe avant le contrôle d'état du compte (UserCheckerListener,
     * qui rendrait sinon le message d'un futur `UserChecker` avant qu'on sache que le
     * jeton est celui de ce compte), sous le chargeur de compte (UserProviderListener,
     * 1024) et avant le jugement de la version des identifiants (128).
     */
    public function testItRunsBeforeTheAccountStateCheckAndBeforeTheCredentialsVersionJudgement(): void
    {
        $order = $this->listenersInOrderOf('api');

        // UserProviderListener est inscrit deux fois (2048 et 1024) : on compare au
        // dernier, celui qui pose le chargeur du fournisseur du firewall.
        $lastPosition = static function (string $class) use ($order): int {
            $positions = array_keys($order, $class, true);
            self::assertNotSame([], $positions, \sprintf('%s n\'est pas inscrit sur le firewall `api`.', $class));

            return max($positions);
        };
        $identity = $lastPosition(SessionOfAnotherAccountRefusalListener::class);

        self::assertGreaterThan($lastPosition(UserProviderListener::class), $identity, 'Le refus passe après le chargeur de compte, dont getUser() dépend.');
        self::assertLessThan($lastPosition(UserCheckerListener::class), $identity, 'Le refus passe avant le contrôle d\'état du compte.');
        self::assertLessThan($lastPosition(SessionBeforePasswordChangeRefusalListener::class), $identity, 'Le refus passe avant le jugement de la version.');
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

    /**
     * Les classes des écouteurs de `CheckPassportEvent` du firewall, dans l'ordre où le
     * répartiteur les appelle (priorité décroissante), un écouteur inscrit deux fois
     * y figurant deux fois.
     *
     * @return list<class-string>
     */
    private function listenersInOrderOf(string $firewall): array
    {
        self::bootKernel();
        $dispatcher = self::getContainer()->get('security.event_dispatcher.'.$firewall);
        self::assertInstanceOf(EventDispatcherInterface::class, $dispatcher);

        $order = [];
        foreach ($dispatcher->getListeners(CheckPassportEvent::class) as $listener) {
            $target = \is_array($listener) ? $listener[0] : $listener;
            if (\is_object($target)) {
                $order[] = $target::class;
            }
        }

        return $order;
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
