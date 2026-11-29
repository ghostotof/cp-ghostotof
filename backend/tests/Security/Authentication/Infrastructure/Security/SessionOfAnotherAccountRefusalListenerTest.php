<?php

declare(strict_types=1);

namespace App\Tests\Security\Authentication\Infrastructure\Security;

use App\Security\Authentication\Application\SecurityAuditLoggerInterface;
use App\Security\Authentication\Infrastructure\Security\SessionOfAnotherAccountException;
use App\Security\Authentication\Infrastructure\Security\SessionOfAnotherAccountRefusalListener;
use App\Security\User\Domain\Entity\CpgUser;
use App\Security\User\Domain\ValueObject\BaseAccessUser;
use App\Shared\Domain\Security\AccountIdClaim;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;
use Symfony\Component\Security\Core\User\UserInterface;
use Symfony\Component\Security\Http\Authenticator\AuthenticatorInterface;
use Symfony\Component\Security\Http\Authenticator\Passport\Badge\UserBadge;
use Symfony\Component\Security\Http\Authenticator\Passport\SelfValidatingPassport;
use Symfony\Component\Security\Http\Event\CheckPassportEvent;
use Symfony\Component\Uid\Uuid;

/**
 * La règle du refus d'un JWT obtenu par un autre compte (#732) sur des passeports
 * écrits à la main : ce que le test HTTP ne peut pas produire — la revendication
 * illisible, l'utilisateur de l'accès de base. Le parcours réel (compte supprimé
 * puis recréé sous le même nom) est dans `SessionBeforePasswordChangeTest`.
 */
final class SessionOfAnotherAccountRefusalListenerTest extends TestCase
{
    /** L'accès de base n'a pas de compte : jamais refusé, quel que soit son payload. */
    public function testAUserThatIsNotAnAccountIsIgnored(): void
    {
        $auditLogger = $this->createMock(SecurityAuditLoggerInterface::class);
        $auditLogger->expects(self::never())->method('sessionRefusedForAnotherAccount');
        $listener = new SessionOfAnotherAccountRefusalListener($auditLogger);

        $listener($this->eventFor(new BaseAccessUser('guest-0123'), null));
        $listener($this->eventFor(new BaseAccessUser('guest-0123'), [AccountIdClaim::NAME => Uuid::v7()->toRfc4122()]));
        $listener($this->eventFor(new BaseAccessUser('guest-0123'), [AccountIdClaim::NAME => 42]));
    }

    /**
     * **Échoue fermé** : une revendication présente qui n'est pas une chaîne n'est pas
     * « absente » (servie) mais illisible, refusée et auditée avec un identifiant
     * présenté `null`.
     */
    #[DataProvider('unreadableClaims')]
    public function testAClaimThatIsNotAStringIsRefusedAndAuditedAsUnreadable(mixed $claim): void
    {
        $account = new CpgUser('jane', 'hashed-password');
        $auditLogger = $this->createMock(SecurityAuditLoggerInterface::class);
        $auditLogger->expects(self::once())->method('sessionRefusedForAnotherAccount')->with($account, self::identicalTo(null));

        $this->expectException(SessionOfAnotherAccountException::class);
        (new SessionOfAnotherAccountRefusalListener($auditLogger))($this->eventFor($account, [AccountIdClaim::NAME => $claim]));
    }

    /** @return iterable<string, array{mixed}> */
    public static function unreadableClaims(): iterable
    {
        yield 'entier' => [42];
        yield 'booléen' => [true];
        yield 'nulle' => [null];
        yield 'tableau' => [['a']];
        yield 'décimale' => [1.5];
    }

    /** Sa propre revendication est servie, et ne laisse aucune ligne. */
    public function testAClaimEqualToTheAccountIsServedAndNotAudited(): void
    {
        $account = new CpgUser('jane', 'hashed-password');
        $auditLogger = $this->createMock(SecurityAuditLoggerInterface::class);
        $auditLogger->expects(self::never())->method('sessionRefusedForAnotherAccount');

        (new SessionOfAnotherAccountRefusalListener($auditLogger))($this->eventFor($account, [AccountIdClaim::NAME => $account->getId()->toRfc4122()]));

        $this->addToAssertionCount(1);
    }

    /**
     * Un jeton d'avant le déploiement n'a pas de revendication : servi, sans ligne d'audit.
     *
     * @param array<string, mixed>|null $payload
     */
    #[DataProvider('payloadsWithoutClaim')]
    public function testATokenWithoutClaimIsServed(?array $payload): void
    {
        $auditLogger = $this->createMock(SecurityAuditLoggerInterface::class);
        $auditLogger->expects(self::never())->method('sessionRefusedForAnotherAccount');

        (new SessionOfAnotherAccountRefusalListener($auditLogger))($this->eventFor(new CpgUser('jane', 'hashed-password'), $payload));

        $this->addToAssertionCount(1);
    }

    /** @return iterable<string, array{array<string, mixed>|null}> */
    public static function payloadsWithoutClaim(): iterable
    {
        yield 'aucun payload' => [null];
        yield 'payload sans revendication' => [['username' => 'jane', 'iat' => 1_793_000_000]];
    }

    /** Une revendication d'un autre compte est refusée, et auditée **avant** de lever, avec l'identifiant présenté. */
    public function testAClaimOfAnotherAccountIsRefusedAndAuditedWithThePresentedId(): void
    {
        $claim = '0190f5b0-0000-7000-8000-000000000000';
        $account = new CpgUser('jane', 'hashed-password');
        $auditLogger = $this->createMock(SecurityAuditLoggerInterface::class);
        $auditLogger->expects(self::once())->method('sessionRefusedForAnotherAccount')->with($account, self::identicalTo($claim));

        try {
            (new SessionOfAnotherAccountRefusalListener($auditLogger))($this->eventFor($account, [AccountIdClaim::NAME => $claim]));
            self::fail('Le refus aurait dû lever.');
        } catch (SessionOfAnotherAccountException $refusal) {
            // Même clé de message qu'un compte supprimé : le corps du 401 n'est pas un oracle.
            self::assertSame('Invalid credentials.', $refusal->getMessageKey());
        }
    }

    /**
     * L'identifiant présenté n'entre dans le journal que s'il est un UUID : une chaîne
     * qui n'en est pas un est refusée comme toute revendication d'un autre compte, mais
     * auditée comme une revendication illisible (`null`). Le jeton est signé par le
     * site, donc la chaîne vient de lui ; le journal n'a pas à porter un contenu non
     * borné pour autant, ni une valeur qu'un futur émetteur y mettrait.
     */
    #[DataProvider('claimsThatAreNotAnUuid')]
    public function testAClaimThatIsNotAnUuidIsRefusedAndAuditedAsUnreadable(string $claim): void
    {
        $account = new CpgUser('jane', 'hashed-password');
        $auditLogger = $this->createMock(SecurityAuditLoggerInterface::class);
        $auditLogger->expects(self::once())->method('sessionRefusedForAnotherAccount')->with($account, self::identicalTo(null));

        $this->expectException(SessionOfAnotherAccountException::class);
        (new SessionOfAnotherAccountRefusalListener($auditLogger))($this->eventFor($account, [AccountIdClaim::NAME => $claim]));
    }

    /** @return iterable<string, array{string}> */
    public static function claimsThatAreNotAnUuid(): iterable
    {
        yield 'un entier en chaîne' => ['42'];
        yield 'une chaîne quelconque' => ['not-an-uuid'];
        yield 'la chaîne vide' => [''];
        yield 'un nom d\'utilisateur' => ['jane'];
        yield 'une chaîne très longue' => [str_repeat('a', 10_000)];
    }

    /** @param array<string, mixed>|null $payload */
    private function eventFor(UserInterface $user, ?array $payload): CheckPassportEvent
    {
        $passport = new SelfValidatingPassport(new UserBadge($user->getUserIdentifier(), static fn (): UserInterface => $user));
        if (null !== $payload) {
            $passport->setAttribute('payload', $payload);
        }

        return new CheckPassportEvent(self::createStub(AuthenticatorInterface::class), $passport);
    }
}
