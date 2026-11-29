<?php

declare(strict_types=1);

namespace App\Mcp\Connection\Infrastructure\Http;

use Symfony\Component\EventDispatcher\Attribute\AsEventListener;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Event\ExceptionEvent;
use Symfony\Component\HttpKernel\Exception\HttpExceptionInterface;
use Symfony\Component\HttpKernel\HttpKernelInterface;
use Symfony\Component\HttpKernel\KernelEvents;

/**
 * Une panne au point de jeton répond `server_error`, au format OAuth (#732).
 *
 * Le contrôleur du point de jeton ne rattrape que les refus d'OAuth : une panne de la base
 * (interblocage, connexion perdue) sortait de la couche OAuth et le noyau la rendait en
 * `application/problem+json`, que le client OAuth ne sait pas lire. La transaction est déjà
 * annulée, le code ou le jeton de rafraîchissement reste échangeable : le client peut
 * présenter à nouveau sa demande, comme l'indique le texte. Aucun rejeu côté serveur.
 *
 * `server_error` n'est pas un code du point de jeton dans la RFC 6749 (§5.2) : choix de
 * confort, aligné sur `OAuthServerException::serverError()` de league.
 *
 * Priorité -64, pour trois raisons :
 * - après le journal du noyau (priorité 0) : la panne reste journalisée en `critical`, ce qui
 *   est voulu, c'est une panne du serveur ;
 * - avant API Platform (-96) et `ApiProblemResponseListener` (-98), qui rendraient du
 *   `application/problem+json` ;
 * - poser une réponse arrête la propagation, les écouteurs suivants ne la réécrivent pas.
 *
 * Rien de la cause ne sort dans le corps : ni état SQL, ni message, ni nom de table. Une
 * exception HTTP (405 sur un GET, par exemple) garde son rendu habituel.
 */
#[AsEventListener(event: KernelEvents::EXCEPTION, priority: -64)]
final readonly class TokenEndpointFailureListener
{
    /** Nom de la route du point de jeton. */
    public const string ROUTE = 'oauth_token';

    public function __invoke(ExceptionEvent $event): void
    {
        if (HttpKernelInterface::MAIN_REQUEST !== $event->getRequestType()) {
            return;
        }

        if (self::ROUTE !== $event->getRequest()->attributes->get('_route')) {
            return;
        }

        if ($event->getThrowable() instanceof HttpExceptionInterface) {
            return;
        }

        $response = new JsonResponse(
            [
                'error' => 'server_error',
                'error_description' => 'The authorization server encountered an unexpected condition. The request can be sent again.',
            ],
            Response::HTTP_INTERNAL_SERVER_ERROR,
        );
        // RFC 6749 §5.1 : une réponse du point de jeton n'est jamais mise en cache.
        $response->headers->set('Cache-Control', 'no-store');
        $response->headers->set('Pragma', 'no-cache');

        $event->setResponse($response);
    }
}
