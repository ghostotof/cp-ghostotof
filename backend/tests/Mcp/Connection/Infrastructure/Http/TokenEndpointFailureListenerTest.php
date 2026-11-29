<?php

declare(strict_types=1);

namespace App\Tests\Mcp\Connection\Infrastructure\Http;

use App\Mcp\Connection\Infrastructure\Http\TokenEndpointFailureListener;
use LogicException;
use PHPUnit\Framework\TestCase;
use ReflectionClass;
use RuntimeException;
use Symfony\Component\EventDispatcher\Attribute\AsEventListener;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Event\ExceptionEvent;
use Symfony\Component\HttpKernel\Exception\BadRequestHttpException;
use Symfony\Component\HttpKernel\HttpKernelInterface;
use Symfony\Component\HttpKernel\KernelEvents;
use Throwable;

/**
 * Une panne du point de jeton répond `server_error` au format OAuth (#732) :
 * l'écouteur ne parle que pour la route du jeton, la requête principale et
 * une exception qui n'est pas HTTP, et ne dit rien de la cause.
 */
final class TokenEndpointFailureListenerTest extends TestCase
{
    public function testAFailureOnTheTokenRouteAnswersServerErrorNotStored(): void
    {
        $event = $this->eventFor(TokenEndpointFailureListener::ROUTE, new LogicException('détail interne SQLSTATE[40P01] mcp_refresh_token'));

        (new TokenEndpointFailureListener())($event);

        $response = $event->getResponse();
        self::assertNotNull($response);
        self::assertSame(Response::HTTP_INTERNAL_SERVER_ERROR, $response->getStatusCode());
        self::assertStringStartsWith('application/json', (string) $response->headers->get('Content-Type'));
        self::assertStringContainsString('no-store', (string) $response->headers->get('Cache-Control'));

        $body = json_decode((string) $response->getContent(), true, flags: JSON_THROW_ON_ERROR);
        self::assertIsArray($body);
        self::assertSame(['error', 'error_description'], array_keys($body));
        self::assertSame('server_error', $body['error']);
        // Le serveur ne promet rien sur l'état du code ou du jeton : une connexion perdue à
        // l'accusé du COMMIT peut avoir validé la rotation (constat 1 de la relecture).
        self::assertSame('The authorization server encountered an unexpected condition.', $body['error_description']);
        self::assertStringNotContainsString('again', $body['error_description']);
        self::assertStringNotContainsStringIgnoringCase('SQLSTATE', (string) $response->getContent());
        self::assertStringNotContainsString('mcp_', (string) $response->getContent());
    }

    /**
     * Une requête malformée (en-têtes contradictoires) : le noyau convertit la
     * `RequestExceptionInterface` en `BadRequestHttpException` avant `kernel.exception`,
     * et la route est déjà connue. Le 400 garde son rendu habituel.
     */
    public function testAnHttpExceptionIsLeftAlone(): void
    {
        $event = $this->eventFor(TokenEndpointFailureListener::ROUTE, new BadRequestHttpException('requête malformée'));

        (new TokenEndpointFailureListener())($event);

        self::assertNull($event->getResponse());
    }

    public function testAnotherRouteIsLeftAlone(): void
    {
        $event = $this->eventFor('oauth_revoke', new LogicException('panne'));

        (new TokenEndpointFailureListener())($event);

        self::assertNull($event->getResponse());
    }

    public function testASubRequestIsLeftAlone(): void
    {
        $event = $this->eventFor(TokenEndpointFailureListener::ROUTE, new LogicException('panne'), HttpKernelInterface::SUB_REQUEST);

        (new TokenEndpointFailureListener())($event);

        self::assertNull($event->getResponse());
    }

    public function testAFailureDuringKernelTerminateIsLeftAlone(): void
    {
        $event = $this->eventFor(TokenEndpointFailureListener::ROUTE, new RuntimeException('panne'), isKernelTerminating: true);

        (new TokenEndpointFailureListener())($event);

        self::assertNull($event->getResponse());
    }

    /**
     * Après le journal du noyau (priorité 0, `critical`), avant l'écouteur d'API Platform
     * `ApiPlatform\Symfony\EventListener\ExceptionListener` (-96, relevé par
     * `bin/console debug:event-dispatcher kernel.exception`) et le format
     * problem+json de l'API (-98) : la panne reste journalisée et ne sort
     * jamais dans l'autre format.
     */
    public function testItRunsAfterTheKernelLoggedTheFailureAndBeforeTheProblemFormat(): void
    {
        $attributes = (new ReflectionClass(TokenEndpointFailureListener::class))->getAttributes(AsEventListener::class);
        self::assertCount(1, $attributes);

        $listener = $attributes[0]->newInstance();
        self::assertSame(KernelEvents::EXCEPTION, $listener->event);
        self::assertLessThan(0, $listener->priority);
        self::assertGreaterThan(-96, $listener->priority);
    }

    private function eventFor(string $route, Throwable $failure, int $requestType = HttpKernelInterface::MAIN_REQUEST, bool $isKernelTerminating = false): ExceptionEvent
    {
        $request = Request::create('/api/oauth/token', 'POST');
        $request->attributes->set('_route', $route);

        return new ExceptionEvent(new class implements HttpKernelInterface {
            public function handle(Request $request, int $type = self::MAIN_REQUEST, bool $catch = true): Response
            {
                return new Response();
            }
        }, $request, $requestType, $failure, $isKernelTerminating);
    }
}
