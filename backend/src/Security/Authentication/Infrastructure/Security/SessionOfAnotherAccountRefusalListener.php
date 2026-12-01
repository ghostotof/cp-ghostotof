<?php

declare(strict_types=1);

namespace App\Security\Authentication\Infrastructure\Security;

use App\Security\Authentication\Application\SecurityAuditLoggerInterface;
use App\Security\User\Domain\Entity\CpgUser;
use App\Shared\Domain\Security\AccountIdClaim;
use Symfony\Component\EventDispatcher\Attribute\AsEventListener;
use Symfony\Component\Security\Http\Authenticator\Passport\Passport;
use Symfony\Component\Security\Http\Event\CheckPassportEvent;
use Symfony\Component\Uid\Uuid;

/**
 * Refuse, sur **toute** l'API authentifiée par le cookie `BEARER`, un JWT de
 * session créé pour **un autre compte** que celui que le fournisseur vient de
 * charger (#732).
 *
 * **Le trou** : le fournisseur d'utilisateurs recharge le compte par son nom
 * d'utilisateur, que le JWT porte. Le jeton d'un compte supprimé (par un
 * `ROLE_SUPER`, ou la purge d'une invitation en attente) servait donc, jusqu'à la
 * fin de `token_ttl`, le compte recréé sous le même nom (`app:user:create`, ou une
 * réinvitation de la même adresse, dont le nom est dérivé), avec les rôles du
 * nouveau compte. La version des identifiants ne le distingue pas : elle vaut 0 des
 * deux côtés. L'identifiant du compte, lui, change à chaque création : le jeton le
 * porte sous la revendication {@see AccountIdClaim::NAME} (posée à sa création,
 * CredentialsVersionClaimListener) et l'écouteur le compare à celui du compte
 * rechargé à cette requête, par `CpgUser::claimsAnotherAccount()`.
 *
 * **Pourquoi `CheckPassportEvent` sur le firewall `api`**, comme son voisin
 * SessionBeforePasswordChangeRefusalListener (les raisons de ce choix, contre
 * `JWTAuthenticatedEvent`, un `UserChecker` ou un authentificateur décoré, y sont
 * écrites) : le passeport porte déjà le payload décodé et le compte rechargé — **aucune
 * lecture de plus**, ni requête SQL ni seconde vérification de signature.
 *
 * **Pourquoi un second écouteur** plutôt qu'étendre celui de la version des
 * identifiants : une responsabilité par classe (l'un juge une version, l'autre
 * une identité), et aucun renommage d'une classe que cinq règles et son test
 * d'inscription citent. Prix : deux écouteurs à lire, sur le même événement et le
 * même dispatcher, à des priorités voisines.
 *
 * **Inscrit sur le seul dispatcher du firewall `api`** (`dispatcher:`) : seul ce
 * firewall a `jwt: ~` (`security.yaml`), donc seul à lire le cookie `BEARER` — le
 * consentement MCP (`/api/oauth/consent`) y passe aussi, et en bénéficie. `login`,
 * `mcp` et `oauth` n'ont pas de passeport JWT ; inscrit globalement, l'écouteur
 * serait recopié sur chacun. SessionOfAnotherAccountRefusalListenerRegistrationTest
 * le pince.
 *
 * **Priorité 300** : sous les deux enregistrements de UserProviderListener (2048,
 * propre au firewall, et 1024, global), qui pour un JWT ne chargent rien : le
 * `UserBadge` de Lexik porte son propre chargeur et UserProviderListener sort
 * aussitôt quand il en trouve un. Le compte est donc chargé paresseusement, par ce
 * chargeur, au **premier** `getUser()` du passeport, qui est celui de cet écouteur ;
 * `UserBadge` le mémorise, UserCheckerListener (256) et le jugement de la version
 * des identifiants (128) réutilisent l'instance, sans requête de plus. Un compte
 * supprimé lève `UserNotFoundException` ici même, au même point qu'un compte
 * recréé. L'écouteur est **au-dessus** de UserCheckerListener (256) et du jugement
 * de la version des identifiants (128).
 *
 * Pourquoi avant UserCheckerListener : il ne refuse rien aujourd'hui pour un
 * `CpgUser` (le vérificateur du firewall est l'`InMemoryUserChecker` de Symfony, qui
 * ne contrôle que ses propres utilisateurs en mémoire, et aucun `user_checker` n'est
 * configuré). Un `UserChecker` ajouté un jour qui lèverait une
 * `CustomUserMessageAccountStatusException` (un compte réinvité encore en attente,
 * par exemple) rendrait son message propre, que `AuthenticatorManager` ne masque pas,
 * à qui présente le jeton d'un **autre** compte : un oracle « ce nom existe, et il
 * est dans cet état ». Placé avant, le refus d'identité répond `Invalid credentials.`
 * d'abord, et tout futur contrôle d'état ne tourne plus que sur un jeton qui est
 * bien celui de ce compte. Le contrôle d'identité ne dépend d'aucun état du compte :
 * il compare deux UUID. La priorité 129 d'origine le plaçait après ce contrôle.
 *
 * Le jugement de la version des identifiants (128,
 * SessionBeforePasswordChangeRefusalListener) reste où il est, après les deux : comparer
 * la version d'un jeton à celle d'un compte qui n'est pas le sien ne dirait rien, et le
 * refus d'identité doit venir en premier et sous sa propre cause dans le journal.
 * SessionOfAnotherAccountRefusalListenerRegistrationTest lit l'ordre sur le vrai
 * répartiteur.
 *
 * **L'accès de base n'est pas concerné** : son utilisateur est un `BaseAccessUser`
 * reconstruit du seul payload (ADR 0003 D6), sans compte — donc sans identifiant à
 * comparer. Le test porte sur la classe de l'utilisateur, jamais sur la présence
 * d'une revendication ; le jeton de l'accès de base n'en porte d'ailleurs aucune.
 *
 * **Une revendication absente est servie** : un JWT émis avant le déploiement n'en
 * porte pas, et chaque session ouverte à ce moment sauterait sinon. La tolérance dure
 * jusqu'à ce que le **dernier pod d'avant #732** soit arrêté (le déploiement est
 * progressif, un `rollout undo` compris, et `k8s/base/backend-deployment.yaml` ne
 * déclare pas de `strategy`) : un pod ancien émet encore des jetons sans `aid`
 * pendant ce temps, puis ces jetons meurent au plus tard `token_ttl` + `clock_skew`
 * après. Les jetons de `lexik:jwt:generate-token` générés **après** le
 * déploiement passent par `JWT_CREATED` et portent `aid`. Mais un jeton généré par
 * cette commande sur un pod **d'avant** #732 n'en porte pas, et avec `--ttl 0` il n'a
 * pas non plus de `exp` (GenerateTokenCommand) : la borne ci-dessus ne l'atteint pas,
 * il reste servi (`aid` absente tolérée) jusqu'à ce que #784 retire la tolérance.
 * **Échoue fermé** pour le reste : une
 * revendication **présente** qui n'est pas une chaîne est illisible, donc refusée.
 * Notre écouteur de création ne l'écrit jamais ainsi, la signature du site garde ce
 * cas hors d'atteinte. Un second authentificateur ajouté un jour sur ce firewall
 * devra porter l'identifiant dans l'attribut `payload`, ou ne pas servir de compte.
 *
 * **Indiscernable d'un compte supprimé** : l'exception rend le même statut et le même
 * corps ({@see SessionOfAnotherAccountException}), et le 401 d'une route protégée
 * efface les deux cookies comme pour tout refus de session (#748). Aucun oracle
 * « ce nom existe de nouveau ».
 *
 * **Chaque refus est audité** (`session-refused-for-another-account`,
 * {@see SecurityAuditLoggerInterface::sessionRefusedForAnotherAccount()}) : le compte
 * courant et l'identifiant présenté, l'IP et le chemin, jamais le jeton ni le nom
 * d'utilisateur. Pas de dédoublonnage, pour les raisons de l'écouteur voisin : une
 * route publique sert la session refusée comme l'anonyme et audite chaque requête, le
 * premier 401 d'une route protégée efface les cookies.
 */
#[AsEventListener(event: CheckPassportEvent::class, priority: 300, dispatcher: 'security.event_dispatcher.api')]
final readonly class SessionOfAnotherAccountRefusalListener
{
    public function __construct(
        private SecurityAuditLoggerInterface $auditLogger,
    ) {
    }

    public function __invoke(CheckPassportEvent $event): void
    {
        $passport = $event->getPassport();
        $user = $passport->getUser();

        if (!$user instanceof CpgUser) {
            return;
        }

        $claim = $this->claimedAccountId($passport);
        // `false` : une revendication présente mais illisible, refusée d'emblée.
        if (false === $claim || $user->claimsAnotherAccount($claim)) {
            // Avant de lever : l'identifiant présenté, jamais le jeton. Le compte
            // courant est lu par le journal. Le journal ne reçoit l'identifiant que
            // s'il est un UUID : `null` pour une revendication illisible, comme pour
            // une chaîne qui n'en est pas un (la valeur n'a aucun sens à écrire).
            $this->auditLogger->sessionRefusedForAnotherAccount($user, \is_string($claim) && Uuid::isValid($claim) ? $claim : null);

            throw new SessionOfAnotherAccountException();
        }
    }

    /**
     * L'identifiant de compte que le payload décodé (signature et échéance déjà
     * vérifiées par Lexik) déclare : la chaîne, `null` quand la revendication est
     * absente (un jeton d'avant le déploiement, servi), `false` quand elle est
     * présente sans être une chaîne.
     */
    private function claimedAccountId(Passport $passport): string|false|null
    {
        $payload = $passport->getAttribute('payload');
        if (!\is_array($payload) || !\array_key_exists(AccountIdClaim::NAME, $payload)) {
            return null;
        }

        $claim = $payload[AccountIdClaim::NAME];

        return \is_string($claim) ? $claim : false;
    }
}
