<?php

declare(strict_types=1);

namespace App\Security\Authentication\Infrastructure\Security;

use Symfony\Component\Security\Core\Exception\AuthenticationException;

/**
 * Le JWT de session présenté a été obtenu par un autre compte que celui que le
 * nom d'utilisateur recharge (#732) : {@see SessionOfAnotherAccountRefusalListener}
 * le refuse.
 *
 * Une AuthenticationException de plus, rattrapée par l'`AuthenticatorManager` du
 * firewall `api` : l'authentificateur JWT de Lexik rend alors son 401 commun
 * (`{"code": 401, "message": …}`), celui que le frontend lit déjà comme une
 * session expirée.
 *
 * **Le corps est celui d'un compte supprimé**, au caractère près : le message est
 * la clé de `BadCredentialsException` (`Invalid credentials.`), que
 * `AuthenticatorManager::handleAuthenticationFailure()` met à la place de la
 * `UserNotFoundException` quand le fournisseur ne trouve plus le compte. Le jeton
 * du compte supprimé répond donc la même chose avant et après la recréation du
 * nom : aucun oracle « ce nom d'utilisateur existe de nouveau ». Une clé propre,
 * comme celle de SessionPredatesPasswordChangeException, dirait précisément ce
 * que cette réponse doit taire. La classe, elle, nomme la cause dans la ligne
 * `Authenticator failed.` du canal `security`, que le client ne lit pas.
 *
 * Message constant : il ne cite ni le compte, ni le jeton, ni les deux
 * identifiants (le canal `security` journalise l'exception, #363). Il hérite le
 * `#[WithHttpStatus(401)]` d'AuthenticationException, d'où son entrée
 * `log_level: info` dans `framework.exceptions` (le niveau qu'elle aurait si elle
 * s'échappait un jour), comme SessionPredatesPasswordChangeException.
 *
 * Dans `Infrastructure/`, pas dans `Domain/Exception` : elle étend une exception
 * du composant Security, dont le domaine ne dépend pas.
 */
final class SessionOfAnotherAccountException extends AuthenticationException
{
    /** Le texte d'un compte introuvable : la clé de `BadCredentialsException`. */
    private const string MESSAGE_KEY = 'Invalid credentials.';

    public function __construct()
    {
        parent::__construct(self::MESSAGE_KEY);
    }

    public function getMessageKey(): string
    {
        return self::MESSAGE_KEY;
    }
}
