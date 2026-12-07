import { describe, expect, it } from 'vitest'
import { StaticPortfolioContentRepository } from '../../../src/infrastructure/portfolio/StaticPortfolioContentRepository'
import { SUPPORTED_LOCALES, type Locale } from '../../../src/domain/portfolio/entities/Locale'
import { isNavigationGroup } from '../../../src/domain/portfolio/entities/NavigationEntry'
import type { NavigationLink } from '../../../src/domain/portfolio/entities/NavigationLink'
import fr from '../../../src/infrastructure/i18n/locales/fr.json'
import en from '../../../src/infrastructure/i18n/locales/en.json'

describe('StaticPortfolioContentRepository', () => {
  const repository = new StaticPortfolioContentRepository()

  /** Tous les liens, groupes dépliés : les assertions sur une page donnée ne dépendent pas de son rangement. */
  function flatLinks(locale: Locale): readonly NavigationLink[] {
    return repository.getNavigationLinks(locale).flatMap((entry) => (isNavigationGroup(entry) ? entry.links : [entry]))
  }

  it.each(SUPPORTED_LOCALES)(
    'active le lien de navigation "À propos" pour la locale %s, le fait pointer vers sa page dédiée et le place en dernier',
    (locale) => {
      const aboutLink = flatLinks(locale).find((link) => link.to.endsWith('/about'))

      expect(aboutLink?.isEnabled).toBe(true)
      expect(aboutLink?.to).toBe(`/${locale}/about`)
      expect(repository.getNavigationLinks(locale).at(-1)).toEqual(aboutLink)
    },
  )

  it.each(SUPPORTED_LOCALES)(
    'active le lien de navigation "Expérience" pour la locale %s et le fait pointer vers sa page dédiée',
    (locale) => {
      const experienceLink = flatLinks(locale).find((link) => link.to.endsWith('/experience'))

      expect(experienceLink?.isEnabled).toBe(true)
      expect(experienceLink?.to).toBe(`/${locale}/experience`)
    },
  )

  it.each(SUPPORTED_LOCALES)(
    'active le lien de navigation "Contact" pour la locale %s et le fait pointer vers sa page dédiée',
    (locale) => {
      const contactLink = flatLinks(locale).find((link) => link.to.endsWith('/contact'))

      expect(contactLink?.isEnabled).toBe(true)
      expect(contactLink?.to).toBe(`/${locale}/contact`)
    },
  )

  /**
   * Décision D8 : l'entrée mène à la page de veille plutôt qu'à l'ancre de la
   * section Technologies, ce qui évite une huitième entrée au menu. Son libellé
   * a suivi — « Compétences » aurait annoncé autre chose que ce qu'il ouvre,
   * la page parlant de versions installées et non de savoir-faire.
   */
  it.each(SUPPORTED_LOCALES)(
    'fait pointer le lien de veille vers la page dédiée pour la locale %s, et non vers une ancre',
    (locale) => {
      const links = flatLinks(locale)

      expect(links.some((link) => link.to.includes('#technologies'))).toBe(false)

      const stackLink = links.find((link) => link.to.endsWith('/stack'))

      expect(stackLink?.isEnabled).toBe(true)
      expect(stackLink?.to).toBe(`/${locale}/stack`)
      expect(stackLink?.label).toBe('fr' === locale ? fr.nav.stack : en.nav.stack)
    },
  )

  it.each(SUPPORTED_LOCALES)('préfixe tous les liens de navigation par la locale %s', (locale) => {
    for (const link of flatLinks(locale)) {
      expect(link.to.startsWith(`/${locale}`)).toBe(true)
    }
  })

  /**
   * Issue #70 puis #88 (décisions du 2026-09-13) : neuf entrées ne tenaient
   * plus sur une ligne, et le regroupement unique « Dossiers » couvrait quatre
   * pages de natures différentes. Deux groupes homogènes : « Parcours »
   * (CV sans identité, parcours technique) et « Retours d'expérience »
   * (études de cas, incidents, contributions) — dans chaque groupe le contenu
   * du palier de base vient en tête. Les URL ne changent pas, le premier
   * niveau reste à six entrées, dans le même ordre qu'avant.
   */
  it.each(SUPPORTED_LOCALES)('regroupe les contenus en deux groupes homogènes, six entrées au premier niveau (%s)', (locale) => {
    const entries = repository.getNavigationLinks(locale)
    const groups = entries.filter(isNavigationGroup)

    expect(entries.map((entry) => entry.label)).toEqual(
      'fr' === locale
        ? [fr.nav.home, fr.nav.stack, fr.nav.career, fr.nav.lessonsLearned, fr.nav.contact, fr.nav.about]
        : [en.nav.home, en.nav.stack, en.nav.career, en.nav.lessonsLearned, en.nav.contact, en.nav.about],
    )
    expect(groups[0]?.links.map((link) => link.to)).toEqual([`/${locale}/anonymous-cv`, `/${locale}/experience`])
    expect(groups[1]?.links.map((link) => link.to)).toEqual([
      `/${locale}/case-studies`,
      `/${locale}/incidents`,
      `/${locale}/contributions`,
    ])
  })

  /**
   * Issue #88 : le CV sans identité portait deux noms (« CV anonyme » dans le
   * menu, « CV sans identité » en titre de page). Un seul désormais — il dit
   * ce qui manque plutôt que de promettre un anonymat.
   */
  it.each(SUPPORTED_LOCALES)('nomme le CV sans identité comme sa page, pas « CV anonyme » (%s)', (locale) => {
    const link = flatLinks(locale).find((entry) => entry.to.endsWith('/anonymous-cv'))

    expect(link?.label).toBe('fr' === locale ? fr.nav.anonymousCv : en.nav.anonymousCv)
  })

  it.each(SUPPORTED_LOCALES)(
    "ne divulgue aucune information personnelle identifiante dans le contenu \"Expérience\" (%s)",
    (locale) => {
      const experience = repository.getExperienceContent(locale)
      const fullText = [experience.eyebrow, experience.description].join(' ')

      expect(fullText).not.toMatch(/[\w.-]+@[\w.-]+\.\w+/)
      expect(fullText).not.toMatch(/https?:\/\//)
      expect(fullText).not.toMatch(/\b0[1-9](\s?\d{2}){4}\b/)
    },
  )

  /**
   * Spec 0007, phase 2 (#653, décision D-E) : la page « Brancher votre assistant »
   * décrit la connexion au palier de confiance dans un bloc `connection` à part ;
   * `served` reste la liste de ce qui est servi sans connexion.
   */
  describe.each(SUPPORTED_LOCALES)('page « Brancher votre assistant » : connexion MCP (%s)', (locale) => {
    const mentions = (text: string, pattern: RegExp): boolean => pattern.test(text)

    it('sert un bloc de connexion pour chaque client qui ouvre le palier de confiance', () => {
      const { connection, clients } = repository.getConnectAssistantContent(locale)
      const guideIds = clients.guides.map((guide) => guide.id)

      // Un identifiant de guide sert de clé de rendu et de `data-testid` : deux
      // guides du même identifiant rendraient deux blocs indiscernables.
      expect(new Set(guideIds).size).toBe(guideIds.length)
      expect(connection.byClient.map((entry) => entry.guideId)).toEqual(['claude-code', 'claude-apps', 'chatgpt', 'phpstorm'])
      for (const entry of connection.byClient) {
        expect(guideIds).toContain(entry.guideId)
        // Une procédure (étapes) ou un avis (note) : jamais une entrée vide.
        expect('steps' in entry ? entry.steps.length : entry.note.length).toBeGreaterThan(0)
      }
    })

    it("explique l'invitation, le consentement, la révocation et les durées", () => {
      const { connection } = repository.getConnectAssistantContent(locale)
      const text = connection.paragraphs.join(' ')

      expect(connection.heading).not.toBe('')
      expect(
        mentions(text, 'fr' === locale ? /palier de confiance.*invitation|invitation.*palier de confiance/s : /trusted tier.*invit|invit.*trusted tier/s),
      ).toBe(true)
      expect(mentions(text, 'fr' === locale ? /consentement/ : /consent/)).toBe(true)
      // Le texte renvoie au menu du compte : il en cite l'entrée telle que le catalogue la nomme.
      expect(text).toContain('fr' === locale ? fr.nav.mcpConnections : en.nav.mcpConnections)
      expect(mentions(text, 'fr' === locale ? /30 jours/ : /30 days/)).toBe(true)
      expect(mentions(text, 'fr' === locale ? /90 jours/ : /90 days/)).toBe(true)
    })

    it('nomme toujours get_nominative_corpus dans neverServed et sert la connexion à part', () => {
      const { neverServed, served } = repository.getConnectAssistantContent(locale)

      expect(neverServed.items[0]).toContain('`get_nominative_corpus`')
      expect(neverServed.items[0]).not.toMatch('fr' === locale ? /pas encore ouverte/i : /not open yet/i)
      expect(served.tiers.map((tier) => tier.id)).not.toContain('trusted')
    })

    it("dit le journal d'une connexion dans le texte de confidentialité", () => {
      const { privacy } = repository.getConnectAssistantContent(locale)

      expect(mentions(privacy.text, 'fr' === locale ? /journal d'audit des connexions/ : /connections’? audit log|audit log of (the )?connections/)).toBe(true)
    })
  })

  it('fournit un contenu différent selon la locale (pas de contenu figé en français)', () => {
    expect(repository.getHeroContent('fr').eyebrow).not.toBe(repository.getHeroContent('en').eyebrow)
    expect(repository.getExperienceContent('fr').eyebrow).not.toBe(repository.getExperienceContent('en').eyebrow)
  })
})
