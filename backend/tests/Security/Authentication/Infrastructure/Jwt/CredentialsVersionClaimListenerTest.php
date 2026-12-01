<?php

declare(strict_types=1);

namespace App\Tests\Security\Authentication\Infrastructure\Jwt;

use App\Security\Authentication\Infrastructure\Jwt\CredentialsVersionClaimListener;
use App\Security\User\Domain\Entity\CpgUser;
use App\Security\User\Domain\ValueObject\BaseAccessUser;
use App\Shared\Domain\Security\AccountIdClaim;
use App\Shared\Domain\Security\CredentialsVersionClaim;
use Lexik\Bundle\JWTAuthenticationBundle\Event\JWTCreatedEvent;
use PHPUnit\Framework\TestCase;

/**
 * La version des identifiants entre dans le JWT **à sa création** (#650, S1,
 * F-A de la seconde relecture), lue sur le `CpgUser` dont le mot de passe vient
 * d'être vérifié — jamais relue en base. C'est ce qui ferme la course : une
 * connexion qui a lu l'ancien hachage porte l'ancienne version, quel que soit
 * l'instant où le jeton est signé.
 */
final class CredentialsVersionClaimListenerTest extends TestCase
{
    public function testTheTokenCarriesTheVersionOfTheAccountItWasCreatedFor(): void
    {
        $account = new CpgUser('jane', 'hashed-password');
        $account->replacePassword('second-hash');
        $account->replacePassword('third-hash');
        $event = new JWTCreatedEvent(['username' => 'jane', 'roles' => ['ROLE_USER']], $account);

        (new CredentialsVersionClaimListener())($event);

        self::assertSame(2, $event->getData()[CredentialsVersionClaim::NAME] ?? null);
        self::assertSame('jane', $event->getData()['username'], 'Les autres revendications sont intactes.');
    }

    /** Un compte jamais changé porte 0, explicitement : l'absence de revendication est celle d'un jeton d'avant le déploiement. */
    public function testAnAccountNeverChangedCarriesVersionZeroExplicitly(): void
    {
        $event = new JWTCreatedEvent(['username' => 'jane'], new CpgUser('jane', 'hashed-password'));

        (new CredentialsVersionClaimListener())($event);

        self::assertArrayHasKey(CredentialsVersionClaim::NAME, $event->getData());
        self::assertSame(0, $event->getData()[CredentialsVersionClaim::NAME]);
    }

    /** L'accès de base n'a pas de compte (ADR 0003 D6) : son jeton ne porte aucune version. */
    public function testTheBaseAccessTokenCarriesNoVersion(): void
    {
        $event = new JWTCreatedEvent(['guest' => true], new BaseAccessUser('guest-0123'));

        (new CredentialsVersionClaimListener())($event);

        self::assertSame(['guest' => true], $event->getData());
    }

    /**
     * Le jeton porte aussi l'identifiant du compte (#732) : le fournisseur
     * recharge par nom d'utilisateur, un compte supprimé puis recréé sous le même
     * nom serait servi par le jeton de l'ancien.
     */
    public function testTheTokenCarriesTheIdentifierOfTheAccountItWasCreatedFor(): void
    {
        $account = new CpgUser('jane', 'hashed-password');
        $event = new JWTCreatedEvent(['username' => 'jane'], $account);

        (new CredentialsVersionClaimListener())($event);

        self::assertSame($account->getId()->toRfc4122(), $event->getData()[AccountIdClaim::NAME] ?? null);
        self::assertSame('jane', $event->getData()['username'], 'Les autres revendications sont intactes.');
    }

    /** L'accès de base n'a pas de compte (ADR 0003 D6) : son jeton ne porte aucun identifiant de compte. */
    public function testTheBaseAccessTokenCarriesNoAccountIdentifier(): void
    {
        $event = new JWTCreatedEvent(['guest' => true], new BaseAccessUser('guest-0123'));

        (new CredentialsVersionClaimListener())($event);

        self::assertArrayNotHasKey(AccountIdClaim::NAME, $event->getData());
    }
}
