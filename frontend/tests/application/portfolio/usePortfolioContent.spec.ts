import { describe, expect, it, vi } from 'vitest'
import { mount } from '@vue/test-utils'
import { defineComponent, h } from 'vue'
import { PORTFOLIO_CONTENT_REPOSITORY, usePortfolioContent } from '../../../src/application/portfolio/usePortfolioContent'
import { createAppI18n } from '../../../src/presentation/i18n'
import { setUnsupportedLocale } from '../../support/unsupportedLocale'
import type { PortfolioContentRepository } from '../../../src/domain/portfolio/repositories/PortfolioContentRepository'

function createStubRepository(): PortfolioContentRepository {
  return {
    getSiteIdentity: () => ({ brandName: 'Stub' }),
    getNavigationLinks: () => [{ label: 'Accueil', to: '/fr', isEnabled: true }],
    getHeroContent: () => ({
      eyebrow: '',
      titleLead: '',
      titleAccent: '',
      description: '',
      callsToAction: [],
      highlights: [],
    }),
    getExperienceContent: () => ({ eyebrow: '', description: '' }),
    getFeaturedTechnologies: () => [],
    getAdditionalTechnologies: () => [],
    getLegalNoticeContent: () => ({ eyebrow: '', title: '', lastUpdated: '', sections: [] }),
    getPrivacyPolicyContent: () => ({ eyebrow: '', title: '', lastUpdated: '', sections: [] }),
    getConnectAssistantContent: () => ({
      eyebrow: '',
      title: '',
      introduction: [],
      serverUrl: { heading: '', description: '', copyLabel: '' },
      served: { heading: '', description: '', tiers: [], prompt: { heading: '', name: '', description: '', arguments: '' } },
      neverServed: { heading: '', items: [] },
      privacy: { text: '', linkLabel: '' },
      connection: { heading: '', paragraphs: [], clientHeadingPrefix: '', byClient: [] },
      clients: { heading: '', description: '', guides: [] },
    }),
  }
}

function mountWithComposable(repository?: PortfolioContentRepository, i18n = createAppI18n()) {
  let captured: ReturnType<typeof usePortfolioContent> | undefined

  const TestComponent = defineComponent({
    setup() {
      captured = usePortfolioContent()
      return () => h('div')
    },
  })

  mount(TestComponent, {
    global: {
      plugins: [i18n],
      provide: repository ? { [PORTFOLIO_CONTENT_REPOSITORY as symbol]: repository } : {},
    },
  })

  return captured
}

describe('usePortfolioContent', () => {
  it("lève une erreur explicite si le repository n'a pas été fourni via provide", () => {
    expect(() => mountWithComposable()).toThrow(/PortfolioContentRepository/)
  })

  it('expose tout le contenu du portfolio, réactif à la locale, à partir du repository injecté', () => {
    const repository = createStubRepository()

    const result = mountWithComposable(repository)

    expect(result?.siteIdentity.value.brandName).toBe('Stub')
    expect(result?.navigationLinks.value).toHaveLength(1)
    expect(result?.heroContent.value).toEqual(repository.getHeroContent('fr'))
  })

  it("une langue d'interface hors du site appelle le dépôt avec la langue par défaut (#748, R228)", async () => {
    const i18n = createAppI18n()
    setUnsupportedLocale(i18n, 'de')
    const getHeroContent = vi.fn(createStubRepository().getHeroContent)
    const repository = { ...createStubRepository(), getHeroContent }

    const result = mountWithComposable(repository, i18n)
    expect(result?.heroContent.value).toBeDefined()

    expect(getHeroContent).toHaveBeenCalledWith('fr')
    expect(getHeroContent).not.toHaveBeenCalledWith('de')
  })
})
