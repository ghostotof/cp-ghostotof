<?php

declare(strict_types=1);

namespace App\Tests\Mcp\Connection\Infrastructure\Http;

use ApiPlatform\Symfony\EventListener\ExceptionListener;
use App\Mcp\Connection\Infrastructure\Http\TokenEndpointFailureListener;
use App\Shared\Infrastructure\Http\ApiProblemResponseListener;
use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;
use Symfony\Component\HttpKernel\EventListener\ErrorListener;
use Symfony\Component\HttpKernel\KernelEvents;

/**
 * L'ordre de `kernel.exception` autour de {@see TokenEndpointFailureListener} (#732), lu sur le
 * répartiteur réel et non sur l'attribut de la classe.
 *
 * Pourquoi ce test existe : l'écouteur ne vaut que par sa place dans la file. Il doit passer
 * après le journal du noyau ({@see ErrorListener::logKernelException()}, priorité 0), pour que la panne
 * reste journalisée en `critical`, et avant l'écouteur d'API Platform ({@see ExceptionListener}, -96) et
 * {@see ApiProblemResponseListener} (-98), qui rendraient la panne en `application/problem+json`, un
 * format que le client OAuth ne sait pas lire. Un test qui lit l'attribut ne verrait ni une
 * priorité surchargée dans la configuration, ni un écouteur d'un autre composant qui change de
 * priorité : le répartiteur, lui, donne l'ordre d'exécution effectif (un rang plus grand passe
 * plus tard).
 */
final class TokenEndpointFailureListenerPriorityTest extends KernelTestCase
{
    public function testItRunsAfterTheKernelLogAndBeforeTheOtherRenderers(): void
    {
        $dispatcher = self::getContainer()->get('event_dispatcher');

        $positions = [];
        foreach ($dispatcher->getListeners(KernelEvents::EXCEPTION) as $position => $listener) {
            $target = \is_array($listener) ? $listener[0] : $listener;

            if ($target instanceof ErrorListener && 'logKernelException' === ($listener[1] ?? null)) {
                $positions['kernelLog'] = $position;
            } elseif ($target instanceof TokenEndpointFailureListener) {
                $positions['tokenFailure'] = $position;
            } elseif ($target instanceof ExceptionListener) {
                $positions['apiPlatform'] = $position;
            } elseif ($target instanceof ApiProblemResponseListener) {
                $positions['apiProblem'] = $position;
            }
        }

        foreach (['kernelLog', 'tokenFailure', 'apiPlatform', 'apiProblem'] as $name) {
            self::assertArrayHasKey($name, $positions, \sprintf('Le répartiteur ne liste pas l\'écouteur « %s » sur kernel.exception.', $name));
        }

        self::assertLessThan(
            $positions['tokenFailure'],
            $positions['kernelLog'],
            'Le journal du noyau doit passer avant l\'écouteur du point de jeton : la panne doit rester journalisée.',
        );
        self::assertLessThan(
            $positions['apiPlatform'],
            $positions['tokenFailure'],
            'L\'écouteur du point de jeton doit passer avant celui d\'API Platform, qui rendrait du problem+json.',
        );
        self::assertLessThan(
            $positions['apiProblem'],
            $positions['tokenFailure'],
            'L\'écouteur du point de jeton doit passer avant ApiProblemResponseListener, qui rendrait du problem+json.',
        );
    }
}
