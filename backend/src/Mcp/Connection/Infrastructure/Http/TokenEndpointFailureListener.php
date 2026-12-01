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
 * `application/problem+json`, que le client OAuth ne sait pas lire. La panne peut survenir
 * avant le COMMIT ou à son accusé : le serveur ne promet donc rien sur l'état du code ou du
 * jeton, et le texte ne propose aucune nouvelle tentative. Un interblocage annule avant le
 * COMMIT et laisse le code échangeable (mesuré par {@see \App\Tests\Mcp\Connection\Presentation\Controller\TokenControllerTest}) ; une connexion
 * perdue pendant l'accusé du COMMIT peut en revanche avoir validé la rotation, et renvoyer
 * l'ancien jeton de rafraîchissement déclencherait la détection de réutilisation, comme renvoyer
 * un code consommé avec son verifier un rejeu prouvé : l'une et l'autre révoquent toute la
 * connexion MCP. Aucun rejeu côté serveur.
 *
 * `server_error` n'est pas un code du point de jeton dans la RFC 6749 (§5.2) : choix de
 * confort, aligné sur {@see \League\OAuth2\Server\Exception\OAuthServerException::serverError()}.
 *
 * Priorité -64, pour trois raisons :
 * - après le journal du noyau (priorité 0) : la panne reste journalisée en `critical`, ce qui
 *   est voulu, c'est une panne du serveur ;
 * - avant l'écouteur d'API Platform ({@see \ApiPlatform\Symfony\EventListener\ExceptionListener}, -96) et
 *   {@see \App\Shared\Infrastructure\Http\ApiProblemResponseListener} (-98), qui rendraient du
 *   `application/problem+json` ;
 * - poser une réponse arrête la propagation, les écouteurs suivants ne la réécrivent pas.
 *
 * Rien de la cause ne sort dans le corps : ni état SQL, ni message, ni nom de table. Une
 * exception HTTP garde son rendu habituel : le cas réel est une requête malformée
 * ({@see \Symfony\Component\HttpFoundation\Exception\RequestExceptionInterface}, en-têtes contradictoires), que le noyau convertit en
 * {@see \Symfony\Component\HttpKernel\Exception\BadRequestHttpException} avant `kernel.exception`. Un 405 sur un GET n'arrive pas
 * jusqu'ici : le routeur le lève avant que `_route` existe.
 */
#[AsEventListener(event: KernelEvents::EXCEPTION, priority: -64)]
final readonly class TokenEndpointFailureListener
{
    /** Nom de la route du point de jeton. */
    public const string ROUTE = 'oauth_token';

    public function __invoke(ExceptionEvent $event): void
    {
        // Pendant `kernel.terminate`, la requête du point de jeton a déjà reçu sa réponse : une
        // panne survenue alors n'est pas une réponse du point de jeton, le noyau la rend par son
        // chemin par défaut, hors format OAuth.
        if ($event->isKernelTerminating()) {
            return;
        }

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
                'error_description' => 'The authorization server encountered an unexpected condition.',
            ],
            Response::HTTP_INTERNAL_SERVER_ERROR,
        );
        // RFC 6749 §5.1 : une réponse du point de jeton n'est jamais mise en cache.
        $response->headers->set('Cache-Control', 'no-store');
        $response->headers->set('Pragma', 'no-cache');

        $event->setResponse($response);
    }
}
