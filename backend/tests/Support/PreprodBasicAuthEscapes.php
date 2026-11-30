<?php

declare(strict_types=1);

namespace App\Tests\Support;

/**
 * Les chemins que la préprod laisse hors de la Basic Auth (#653), et la lecture
 * qu'ingress-nginx fait d'un chemin brut : UNE seule source, lue par
 * `PreprodBasicAuthScopeTest` (les manifestes) et `RouteRawPathParityTest` (les
 * routes). Ajouter un chemin ici, c'est le faire relire par les deux gardes.
 */
final class PreprodBasicAuthEscapes
{
    /**
     * Table FERMÉE des routes de chaque objet Ingress hors Basic Auth : chemin
     * => `service:port`, telle que l'hôte de la préprod les sert une fois les
     * patchs de l'overlay appliqués.
     */
    public const array ROUTES = [
        'cp-ghostotof-healthz' => [
            '/healthz' => 'frontend:80',
        ],
        'cp-ghostotof-oauth-metadata' => [
            '/.well-known/oauth-protected-resource/api/mcp' => 'backend:80',
            '/.well-known/oauth-authorization-server/api/oauth' => 'backend:80',
        ],
        'cp-ghostotof-mcp-oauth' => [
            '/api/mcp' => 'backend:80',
            '/api/oauth/revoke' => 'backend:80',
            '/api/oauth/token' => 'backend:80',
        ],
    ];

    /**
     * Le nom de la route Symfony qui sert chaque chemin de `ROUTES`, relevé de
     * `debug:router`. `/healthz` n'y figure pas : nginx le sert, pas Symfony.
     */
    public const array SYMFONY_ROUTE_NAMES = [
        '/.well-known/oauth-protected-resource/api/mcp' => 'oauth_protected_resource_metadata',
        '/.well-known/oauth-authorization-server/api/oauth' => 'oauth_authorization_server_metadata',
        '/api/mcp' => '_mcp_endpoint_portfolio',
        '/api/oauth/revoke' => 'oauth_revoke',
        '/api/oauth/token' => 'oauth_token',
    ];

    /**
     * Tous les chemins hors Basic Auth, triés.
     *
     * @return list<string>
     */
    public static function paths(): array
    {
        $paths = [];
        foreach (self::ROUTES as $routes) {
            foreach (array_keys($routes) as $path) {
                $paths[] = $path;
            }
        }
        sort($paths);

        return $paths;
    }

    /**
     * Normalisation d'ingress-nginx : décodage `%XX`, fusion des `/`, segments point (RFC 3986 §5.2.4).
     *
     * Écart assumé : une remontée au-delà de la racine reste à la racine ici, là
     * où nginx répond 400. Ce n'est pas seulement du côté sûr, c'est NÉCESSAIRE :
     * `Request::prepareBaseUrl` retire `/index.php` du chemin, donc pour
     * `/index.php/../api/mcp` nginx lit `/api/mcp` (sorti de la Basic Auth) quand
     * Symfony route `/../api/mcp`. Sans la bascule à la racine, une route
     * `/{a}/api/mcp` ne serait pas signalée (`testTheSimulationFlagsTheIndexPhpClimb…`).
     */
    public static function nginxNormalize(string $raw): string
    {
        // nginx décode TOUTE séquence %XX, une seule fois, avant de fusionner et de résoudre.
        $path = rawurldecode($raw);
        $path = (string) preg_replace('#/{2,}#', '/', $path);

        $output = [];
        $segments = explode('/', $path);
        $last = array_key_last($segments);
        foreach ($segments as $index => $segment) {
            if ('..' === $segment) {
                if (\count($output) > 1) {
                    array_pop($output);
                }
                if ($index === $last) {
                    $output[] = '';
                }
            } elseif ('.' === $segment) {
                if ($index === $last) {
                    $output[] = '';
                }
            } else {
                $output[] = $segment;
            }
        }

        return implode('/', $output);
    }
}
