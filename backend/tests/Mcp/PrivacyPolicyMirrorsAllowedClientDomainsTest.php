<?php

declare(strict_types=1);

namespace App\Tests\Mcp;

use App\Tests\Support\RepositoryFiles;
use PHPUnit\Framework\Attributes\DataProvider;
use Symfony\Bundle\FrameworkBundle\Test\KernelTestCase;

/**
 * La politique de confidentialité (section « Transferts » du catalogue `privacyPolicy`)
 * recopie à la main la liste fermée des domaines CIMD autorisés,
 * `app.mcp.cimd.allowed_domains` : ce sont les seuls hôtes hors UE où le serveur va lire
 * le document public d'un client MCP déclaré (#651, #653).
 *
 * Ajouter un domaine à la configuration sans le nommer dans la politique ferait
 * appeler un service que la page tait ; retirer un domaine sans corriger la page la
 * ferait mentir dans l'autre sens. Ce test lit le paramètre du conteneur, puis la
 * parenthèse de chaque langue, et exige le même ensemble.
 */
final class PrivacyPolicyMirrorsAllowedClientDomainsTest extends KernelTestCase
{
    /**
     * Chaque langue du catalogue, avec le motif qui capture la parenthèse des domaines.
     *
     * @return iterable<string, array{string, non-empty-string}>
     */
    public static function locales(): iterable
    {
        yield 'fr' => ['fr', '/clients MCP déclarés \(([^)]+)\)/u'];
        yield 'en' => ['en', '/declared MCP clients \(([^)]+)\)/u'];
    }

    /**
     * La parenthèse de la politique nomme exactement les domaines autorisés, ni plus ni moins.
     *
     * @param non-empty-string $pattern
     */
    #[DataProvider('locales')]
    public function testThePolicyNamesExactlyTheAllowedClientDomains(string $locale, string $pattern): void
    {
        $content = RepositoryFiles::read(RepositoryFiles::repository(\sprintf('frontend/src/infrastructure/portfolio/content/%s.ts', $locale)));

        // Une seule occurrence : une seconde phrase pourrait nommer une autre liste.
        self::assertSame(1, preg_match_all($pattern, $content, $matches), \sprintf('La politique « %s » doit nommer une seule fois la liste des domaines des clients MCP déclarés.', $locale));

        $named = array_map(trim(...), explode(',', $matches[1][0]));

        self::assertSame(
            $this->sorted($this->allowedDomains()),
            $this->sorted($named),
            \sprintf('La politique « %s » doit nommer exactement les domaines de `app.mcp.cimd.allowed_domains`.', $locale),
        );
    }

    /**
     * La liste fermée telle que le conteneur la sert au gardien des clients CIMD.
     *
     * @return list<string>
     */
    private function allowedDomains(): array
    {
        // Le conteneur type déjà le paramètre en `array<int, string>` (PHPStan le sait) :
        // reste à exclure la liste vide, qui rendrait la comparaison vraie pour une page muette.
        $domains = array_values(self::getContainer()->getParameter('app.mcp.cimd.allowed_domains'));

        self::assertNotSame([], $domains, 'La liste des domaines autorisés ne doit pas être vide.');

        return $domains;
    }

    /**
     * @param list<string> $names
     *
     * @return list<string>
     */
    private function sorted(array $names): array
    {
        sort($names);

        return $names;
    }
}
