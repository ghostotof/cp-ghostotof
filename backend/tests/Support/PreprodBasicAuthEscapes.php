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
     * Chaque segment littéral de ces chemins, sans doublon : ce qu'une variable
     * de route doit pouvoir valoir pour qu'une remontée `..` retombe sur l'un
     * d'eux. Calculés, jamais recopiés : un chemin de plus ajoute ses segments.
     *
     * @return list<string>
     */
    public static function literalSegments(): array
    {
        $segments = [];
        foreach (self::paths() as $path) {
            foreach (explode('/', $path) as $segment) {
                if ('' !== $segment) {
                    $segments[$segment] = true;
                }
            }
        }

        return array_map(strval(...), array_keys($segments));
    }

    /** Normalisation d'ingress-nginx : décodage `%XX`, fusion des `/`, segments point (RFC 3986 §5.2.4). */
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
