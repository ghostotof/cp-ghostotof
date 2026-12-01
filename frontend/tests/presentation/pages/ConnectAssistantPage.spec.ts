/**
 * @vitest-environment-options { "url": "https://site.example.test/fr/connect-your-assistant" }
 *
 * Origine distinctive, posée pour ce seul fichier : l'URL du serveur affichée
 * doit en venir. Avec l'origine par défaut de jsdom (`http://localhost:3000`),
 * une URL écrite en dur sur `localhost` passerait le test.
 */
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { nextTick } from 'vue'
import { flushPromises, mount } from '@vue/test-utils'
import { createMemoryHistory, createRouter, type RouteLocationNormalized } from 'vue-router'
import ConnectAssistantPage from '../../../src/presentation/pages/ConnectAssistantPage.vue'
import { PORTFOLIO_CONTENT_REPOSITORY } from '../../../src/application/portfolio/usePortfolioContent'
import { StaticPortfolioContentRepository } from '../../../src/infrastructure/portfolio/StaticPortfolioContentRepository'
import { createAppI18n, i18n as appI18n } from '../../../src/presentation/i18n'
import { router as appRouter } from '../../../src/presentation/router'
import { applySeoMeta } from '../../../src/presentation/router/seo'
import { ANNOUNCEMENT_DELAY_MS } from '../../../src/presentation/ui/CopyableCode.vue'
import { SUPPORTED_LOCALES, type Locale } from '../../../src/domain/portfolio/entities/Locale'
import { expectNoAccessibilityViolation } from '../../support/axe'
import { removeClipboard, stubClipboard, type WriteText } from '../../support/clipboard'
import fr from '../../../src/infrastructure/i18n/locales/fr.json'
import en from '../../../src/infrastructure/i18n/locales/en.json'

const SERVER_URL = 'https://site.example.test/api/mcp'
const StubPage = { template: '<div />' }

/**
 * Catalogue de la phase 1 (spec 0007, « Catalogue des outils ») : ce que la page
 * annonce doit être ce que le serveur sert, ni plus ni moins, dans les deux
 * langues. `get_nominative_corpus` est à part : listé, mais jamais servi sans
 * connexion MCP — la page le range dans « ce qui n'est jamais servi ».
 */
const ANONYMOUS_TIER_TOOLS = [
  'get_about',
  'get_quality',
  'get_technical_background',
  'list_contributions',
  'list_incidents',
  'get_tech_watch',
  'get_contact_info',
]
const BASE_TIER_TOOLS = ['get_anonymous_cv', 'list_case_studies']

async function mountPage(
  locale: Locale = 'fr',
  repository: StaticPortfolioContentRepository = new StaticPortfolioContentRepository(),
) {
  const i18n = createAppI18n()
  i18n.global.locale.value = locale
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: '/:locale(fr|en)/connect-your-assistant', name: 'connect-assistant', component: StubPage },
      { path: '/:locale(fr|en)/privacy-policy', name: 'privacy-policy', component: StubPage },
    ],
  })
  await router.push(`/${locale}/connect-your-assistant`)
  await router.isReady()

  return mount(ConnectAssistantPage, {
    global: {
      plugins: [router, i18n],
      provide: { [PORTFOLIO_CONTENT_REPOSITORY as symbol]: repository },
    },
  })
}

describe('ConnectAssistantPage', () => {
  let writeText: WriteText

  beforeEach(() => {
    writeText = stubClipboard()
  })

  afterEach(() => {
    removeClipboard()
  })

  it('se rend en français, sous un titre de niveau page', async () => {
    const wrapper = await mountPage('fr')

    expect(wrapper.find('h1').text()).toBe('Brancher votre assistant')
  })

  it('se rend en anglais, sous un titre de niveau page', async () => {
    const wrapper = await mountPage('en')

    expect(wrapper.find('h1').text()).toBe('Connect your assistant')
  })

  it("affiche l'URL du serveur construite depuis l'origine de la page", async () => {
    const wrapper = await mountPage()

    expect(window.location.origin).toBe('https://site.example.test')
    expect(wrapper.find('[data-testid="mcp-server-url"] code').text()).toBe(SERVER_URL)
  })

  it.each(SUPPORTED_LOCALES)(
    'donne la configuration de chaque client courant (%s)',
    async (locale) => {
      const wrapper = await mountPage(locale)
      const clientNames = wrapper.findAll('[data-testid^="mcp-client-"] h3').map((heading) => heading.text())

      expect(clientNames).toEqual(['Claude Code', 'Claude Desktop & claude.ai', 'ChatGPT', 'Cursor', 'PhpStorm'])
    },
  )

  it("donne à Claude Code une commande portant l'URL du serveur", async () => {
    const wrapper = await mountPage()

    expect(wrapper.find('[data-testid="mcp-client-claude-code"] pre code').text()).toBe(
      `claude mcp add --transport http cp-ghostotof ${SERVER_URL}`,
    )
  })

  it.each(['cursor', 'phpstorm'])('donne à %s un fragment JSON mcpServers portant l’URL du serveur', async (client) => {
    const wrapper = await mountPage()
    const json = JSON.parse(wrapper.find(`[data-testid="mcp-client-${client}"] pre code`).text())

    expect(json).toEqual({ mcpServers: { 'cp-ghostotof': { url: SERVER_URL } } })
  })

  it.each(['claude-apps', 'chatgpt'])('donne à %s l’URL du serveur à saisir', async (client) => {
    const wrapper = await mountPage()

    expect(wrapper.find(`[data-testid="mcp-client-${client}"] pre code`).text()).toBe(SERVER_URL)
  })

  it.each(SUPPORTED_LOCALES)('liste les outils servis par palier, sans connexion (%s)', async (locale) => {
    const wrapper = await mountPage(locale)
    const toolsOf = (tier: string) =>
      wrapper.findAll(`[data-testid="mcp-tier-${tier}"] li code`).map((code) => code.text())

    expect(toolsOf('anonymous')).toEqual(ANONYMOUS_TIER_TOOLS)
    expect(toolsOf('base')).toEqual(BASE_TIER_TOOLS)
  })

  it.each(SUPPORTED_LOCALES)('présente le prompt du serveur et ses arguments (%s)', async (locale) => {
    const prompt = (await mountPage(locale)).find('[data-testid="mcp-prompt"]')

    expect(prompt.findAll('code').map((code) => code.text())).toEqual(['present_for_role', 'role', 'locale', 'fr', 'en'])
    // La borne publiée par l'argument (PromptRole::MAX_CHARACTERS côté serveur).
    expect(prompt.text()).toContain('500')
  })

  it('dit ce que le serveur ne sert jamais : rien de nominatif sans connexion MCP, aucune écriture, aucun appel de modèle', async () => {
    const neverServed = (await mountPage('fr')).find('[data-testid="mcp-never-served"]').text()

    expect(neverServed).toContain('get_nominative_corpus')
    expect(neverServed).toContain('connexion MCP')
    expect(neverServed).toContain('écriture')
    expect(neverServed).toContain('modèle')
  })

  it('dit en anglais ce que le serveur ne sert jamais', async () => {
    const neverServed = (await mountPage('en')).find('[data-testid="mcp-never-served"]').text()

    expect(neverServed).toContain('get_nominative_corpus')
    expect(neverServed).toContain('MCP connection')
    expect(neverServed).toContain('write')
    expect(neverServed).toContain('model')
  })

  it('renvoie à la politique de confidentialité pour le journal des appels', async () => {
    const wrapper = await mountPage('en')

    expect(wrapper.find('a[href="/en/privacy-policy"]').exists()).toBe(true)
  })

  /**
   * Un bouton par bloc, nommé par ce qu'il copie : sans le complément, un
   * lecteur d'écran entendrait six « Copier » identiques.
   */
  it('nomme chaque bouton de copie différemment', async () => {
    const wrapper = await mountPage()
    const names = wrapper.findAll('button').map((button) => button.text())
    const guides = new StaticPortfolioContentRepository().getConnectAssistantContent('fr').clients.guides

    // L'URL du serveur, puis un bloc par client.
    expect(names.length).toBe(1 + guides.length)
    expect(new Set(names).size).toBe(names.length)
    expect(names.every((name) => name.startsWith('Copier '))).toBe(true)
  })

  it('copie la commande Claude Code et annonce la copie', async () => {
    const wrapper = await mountPage()
    const block = wrapper.find('[data-testid="mcp-client-claude-code"]')

    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    try {
      await block.find('button').trigger('click')
      await flushPromises()
      vi.advanceTimersByTime(ANNOUNCEMENT_DELAY_MS)
      await nextTick()
    } finally {
      vi.useRealTimers()
    }

    expect(writeText).toHaveBeenCalledWith(`claude mcp add --transport http cp-ghostotof ${SERVER_URL}`)
    expect(block.find('[role="status"]').text()).toBe(fr.common.copied)
  })

  /**
   * Le bloc de connexion au palier de confiance (spec 0007, phase 2, #653) : un
   * h2, puis un h3 par client, dont le nom est celui du guide de `clients.guides`
   * que désigne `guideId`, précédé de `clientHeadingPrefix` pour ne pas répéter le
   * titre du guide. Les textes se lisent dans le contenu, jamais recopiés.
   */
  describe('bloc de connexion au palier de confiance', () => {
    const contentOf = (locale: Locale) => new StaticPortfolioContentRepository().getConnectAssistantContent(locale)
    const nameOf = (locale: Locale, guideId: string) =>
      contentOf(locale).clients.guides.find((guide) => guide.id === guideId)?.name
    /** Le titre du bloc d'un client : le préfixe de la langue, puis le nom du guide. */
    const headingOf = (locale: Locale, guideId: string) =>
      `${contentOf(locale).connection.clientHeadingPrefix} ${nameOf(locale, guideId)}`

    it('rend le bloc de connexion en h2, puis un h3 par client, sans saut de niveau', async () => {
      const { connection } = contentOf('fr')
      const section = (await mountPage('fr')).find('[data-testid="mcp-connection"]')
      const headings = section.findAll('h2, h3')

      expect(section.attributes('aria-labelledby')).toBe(section.find('h2').attributes('id'))
      expect(headings[0]?.element.tagName).toBe('H2')
      expect(headings[0]?.text()).toBe(connection.heading)
      expect(headings.slice(1).map((heading) => heading.element.tagName)).toEqual(
        connection.byClient.map(() => 'H3'),
      )
      expect(headings.slice(1).map((heading) => heading.text())).toEqual(
        connection.byClient.map((entry) => headingOf('fr', entry.guideId)),
      )
      connection.paragraphs.forEach((paragraph) => expect(section.text()).toContain(paragraph.slice(0, 40)))
    })

    it('place le bloc après « ce qui n’est jamais servi » et avant la configuration des clients', async () => {
      const wrapper = await mountPage('fr')
      const headings = wrapper.findAll('h2').map((heading) => heading.text())
      const { neverServed, connection, clients } = contentOf('fr')

      expect(headings.indexOf(connection.heading)).toBe(headings.indexOf(neverServed.heading) + 1)
      expect(headings.indexOf(clients.heading)).toBe(headings.indexOf(connection.heading) + 1)
    })

    it.each(SUPPORTED_LOCALES)(
      'rend les étapes de chaque client en liste ordonnée, avec le titre du bloc (%s)',
      async (locale) => {
        const { connection } = contentOf(locale)
        const section = (await mountPage(locale)).find('[data-testid="mcp-connection"]')
        const withSteps = connection.byClient.filter((entry) => 'steps' in entry)

        expect(withSteps.length).toBeGreaterThan(0)
        for (const entry of withSteps) {
          const block = section.find(`[data-testid="mcp-connection-${entry.guideId}"]`)

          expect(block.find('h3').text()).toBe(headingOf(locale, entry.guideId))
          expect(block.findAll('ol')).toHaveLength(1)
          // Un code entre accents graves devient un <code>, comme aux étapes des guides.
          expect(block.findAll('ol > li').map((item) => item.text())).toEqual(
            entry.steps.map((step) => step.replaceAll('`', '')),
          )
          expect(block.findAll('ol code').map((code) => code.text())).toEqual(
            entry.steps.flatMap((step) => [...step.matchAll(/`([^`]+)`/g)].map((match) => match[1])),
          )
        }
      },
    )

    /** Un avis (l'état d'un client) n'est pas une procédure : « 1., 2. » serait annoncé pour rien. */
    it.each(SUPPORTED_LOCALES)("rend l'avis ChatGPT en paragraphe, pas en liste d'étapes (%s)", async (locale) => {
      const entry = contentOf(locale).connection.byClient.find((candidate) => candidate.guideId === 'chatgpt')
      const block = (await mountPage(locale)).find('[data-testid="mcp-connection-chatgpt"]')

      expect(entry && 'note' in entry).toBe(true)
      expect(block.find('h3').text()).toBe(headingOf(locale, 'chatgpt'))
      expect(block.find('ol').exists()).toBe(false)
      expect(block.find('li').exists()).toBe(false)
      expect(block.find('p').text()).toBe(entry && 'note' in entry ? entry.note : undefined)
    })

    /** La navigation par titres ne doit pas montrer deux fois « Claude Code », « ChatGPT »… */
    it.each(SUPPORTED_LOCALES)('ne répète aucun titre h3 de la page (%s)', async (locale) => {
      const titles = (await mountPage(locale)).findAll('h3').map((heading) => heading.text().trim())

      expect(titles.length).toBeGreaterThan(0)
      expect(new Set(titles).size).toBe(titles.length)
    })

    it('rend le bloc en anglais sous la locale en', async () => {
      const { connection } = contentOf('en')
      const section = (await mountPage('en')).find('[data-testid="mcp-connection"]')

      expect(section.find('h2').text()).toBe(connection.heading)
      expect(connection.heading).not.toBe(contentOf('fr').connection.heading)
      expect(section.text()).toContain(connection.paragraphs[0]?.slice(0, 40))
    })

    it('ne rend pas une entrée dont le guide est inconnu, et garde le reste de la page', async () => {
      const repository = new StaticPortfolioContentRepository()
      const content = repository.getConnectAssistantContent('fr')
      vi.spyOn(repository, 'getConnectAssistantContent').mockReturnValue({
        ...content,
        connection: {
          ...content.connection,
          byClient: [...content.connection.byClient, { guideId: 'inconnu' as never, steps: ['Étape orpheline'] }],
        },
      })
      const section = (await mountPage('fr', repository)).find('[data-testid="mcp-connection"]')

      expect(section.findAll('h3')).toHaveLength(content.connection.byClient.length)
      expect(section.text()).not.toContain('Étape orpheline')
    })

    it.each(SUPPORTED_LOCALES)('ne présente aucune violation axe avec le bloc de connexion (%s)', async (locale) => {
      const wrapper = await mountPage(locale)

      expect(wrapper.find('[data-testid="mcp-connection"]').exists()).toBe(true)
      await expectNoAccessibilityViolation(wrapper)
    })
  })

  /**
   * Formulation de la page (#653, série 13) : ces cas ont pour sujet ce que la page
   * affirme, d'après le registre des traitements ; ils gardent donc des littéraux
   * courts, par langue, plutôt que de lire le catalogue.
   */
  describe('formulation des paliers, du journal et du renvoi', () => {
    const contentOf = (locale: Locale) => new StaticPortfolioContentRepository().getConnectAssistantContent(locale)
    const WORDING: Record<Locale, { tiers: string; reading: string; below: string; above: string }> = {
      fr: {
        tiers: 'Pour les paliers anonyme et de base',
        reading: 'chaque lecture du corpus nominatif',
        below: 'plus bas',
        above: 'plus haut',
      },
      en: {
        tiers: 'For the anonymous and base tiers',
        reading: 'each reading of the nominative corpus',
        below: 'below',
        above: 'above',
      },
    }

    it.each(SUPPORTED_LOCALES)("n'annonce plus « ni compte ni jeton » pour tous les paliers (%s)", async (locale) => {
      const { introduction } = contentOf(locale)
      const rendered = (await mountPage(locale)).find('h1').element.parentElement?.textContent ?? ''

      expect(introduction[1]).toContain(WORDING[locale].tiers)
      expect(rendered).toContain(WORDING[locale].tiers)
    })

    it.each(SUPPORTED_LOCALES)(
      'inscrit chaque lecture du corpus nominatif au journal, dans la note de confidentialité (%s)',
      async (locale) => {
        const { privacy } = contentOf(locale)

        expect(privacy.text).toContain(WORDING[locale].reading)
      },
    )

    it.each(SUPPORTED_LOCALES)(
      'envoie vers la configuration du client, plus bas, pour le connecteur claude.ai (%s)',
      async (locale) => {
        const entry = contentOf(locale).connection.byClient.find((candidate) => candidate.guideId === 'claude-apps')
        const firstStep = entry !== undefined && 'steps' in entry ? (entry.steps[0] ?? '') : ''

        expect(firstStep).toContain(WORDING[locale].below)
        expect(firstStep).not.toContain(WORDING[locale].above)
      },
    )
  })

  it('ne saute aucun niveau de titre (h1 → h2 → h3)', async () => {
    const levels = (await mountPage()).findAll('h1, h2, h3, h4').map((heading) => Number(heading.element.tagName[1]))

    levels.forEach((level, index) => {
      if (index > 0) expect(level - levels[index - 1]).toBeLessThanOrEqual(1)
    })
    expect(levels[0]).toBe(1)
  })

  it.each(SUPPORTED_LOCALES)('ne présente aucune violation d’accessibilité détectable (%s)', async (locale) => {
    await expectNoAccessibilityViolation(await mountPage(locale))
  })
})

/**
 * Les `meta` de la vraie route, lus par `resolve()` (aucune navigation, aucun
 * garde, l'historique du routeur intact), passés à la vraie `applySeoMeta`, que
 * le routeur appelle dans son `afterEach`. Deux singletons restent, par
 * construction : la route n'existe que dans le routeur de l'application, et
 * `applySeoMeta` traduit avec l'i18n de l'application — dont la langue est
 * posée ici comme le ferait le `beforeEach`, puis remise à sa valeur.
 */
describe('ConnectAssistantPage — SEO', () => {
  const description = () => document.querySelector('meta[name="description"]')?.getAttribute('content')
  const robots = () => document.querySelector('meta[name="robots"]')?.getAttribute('content')

  function applySeoFor(path: string): void {
    const route = appRouter.resolve(path)
    appI18n.global.locale.value = route.params.locale as Locale
    // `resolve()` type `name` comme pouvant être null (route inconnue) ; celle-ci
    // est nommée, ce que la première assertion vérifie.
    applySeoMeta(route as RouteLocationNormalized)
  }

  afterEach(() => {
    appI18n.global.locale.value = 'fr'
    document.head.querySelectorAll('meta, link').forEach((node) => node.remove())
    document.title = ''
  })

  it('pose un titre et une description en français, page indexable', () => {
    applySeoFor('/fr/connect-your-assistant')

    expect(appRouter.resolve('/fr/connect-your-assistant').name).toBe('connect-assistant')
    expect(document.title).toBe(`CP-Ghostotof — ${fr.seo.connectAssistant.title}`)
    expect(description()).toContain('MCP')
    expect(robots()).toBe('index, follow')
  })

  it('pose un titre et une description en anglais, page indexable', () => {
    applySeoFor('/en/connect-your-assistant')

    expect(document.title).toBe(`CP-Ghostotof — ${en.seo.connectAssistant.title}`)
    expect(description()).toContain('MCP')
    expect(robots()).toBe('index, follow')
  })

  it('décrit la page autrement dans chaque langue', () => {
    applySeoFor('/fr/connect-your-assistant')
    const french = description()
    applySeoFor('/en/connect-your-assistant')

    expect(description()).not.toBe(french)
  })
})
