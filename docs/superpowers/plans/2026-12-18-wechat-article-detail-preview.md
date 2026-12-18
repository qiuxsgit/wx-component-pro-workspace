# 微信图文详情手机预览 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在详情弹窗中按手机首屏阅读微信图文，文章长度不影响弹窗尺寸。

**Architecture:** 详情和编辑器共用 ArticlePreview。详情外层按剩余空间缩放，内部仅正文滚动。

**Tech Stack:** React 19、Ant Design 6、CSS、Vitest、jsdom。

## Global Constraints

[设计](../specs/2026-12-18-wechat-article-detail-preview-design.md)要求 375 × 812 CSS 像素，互动项只占位，不改数据接口或编辑器布局。当前 develop 工作树内操作，不自动模拟浏览器交互。

---

### Task 1: 统一微信阅读预览并隔离滚动

**Files:** 在 `wx-component-pro-console/src/pages/officialContent/` 新建 ArticleDetail.test.tsx，修改 ContentPage.tsx、Drafts.tsx、Materials.tsx、Publications.tsx、ArticleDetail.tsx、DraftEditor.tsx 和 content.css。

**Interfaces:** 以 `account: WeChatAccount` 代替各层的 `accountName: string`，从已有账号取昵称和头像。ArticlePreview 接收 `cover?: string`，由详情决定历史封面。

- [x] 在 ArticleDetail.test.tsx 写入回归用例。

```tsx
// @vitest-environment jsdom
import { act } from 'react'
import { createRoot } from 'react-dom/client'
import { afterEach, expect, it, vi } from 'vitest'
import { ArticleDetail } from './ArticleDetail'

const account = { appid: 'wx1', nick_name: '测试公众号', head_img: '/avatar.png', account_type: 1, auth_status: 1 }
const articles = [
  { title: '第一篇', content: '<p>首段</p>', need_open_comment: 1, show_cover_pic: 1, thumb_media_id: 'cover' },
  { title: '第二篇', need_open_comment: 0 },
]
let view: ReturnType<typeof createRoot>

afterEach(async () => {
  await act(async () => view.unmount())
  vi.unstubAllGlobals()
})

async function openDetail(kind: '草稿' | '历史图文', image = account.head_img) {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  const computedStyle = window.getComputedStyle
  vi.stubGlobal('getComputedStyle', (element: Element) => computedStyle(element))
  view = createRoot(document.createElement('div'))
  await act(async () => view.render(<ArticleDetail kind={kind} account={{ ...account, head_img: image }}
    path="/content" item={{ articles }} onClose={vi.fn()} />))
}

const preview = () => document.querySelector('[aria-label="手机预览"]')!

it('微信上下栏独立于正文，切篇回到顶部并更新留言入口', async () => {
  await openDetail('草稿')
  const phone = preview()
  expect(phone.parentElement?.querySelector(':scope > .oa-detail-meta')).toBeTruthy()
  expect(phone.querySelector('header + article + footer')).toBeTruthy()
  expect(phone.querySelector('footer img')?.getAttribute('src')).toBe('/avatar.png')
  expect(phone.querySelector('footer')?.textContent).toBe('测试公众号赞分享推荐留言')
  const article = phone.querySelector('article')!
  expect(article.textContent).toContain('首段')
  article.scrollTop = 120
  await act(async () => document.querySelectorAll<HTMLButtonElement>('.oa-article-select')[1].click())
  expect(preview().querySelector('article')?.scrollTop).toBe(0)
  expect(preview().querySelector('h2')?.textContent).toBe('第二篇')
  expect(preview().querySelector('footer')?.textContent).toBe('测试公众号赞分享推荐')
})

it('草稿保留封面缩略图，正文不插入封面或展示旧开关', async () => {
  await openDetail('草稿')
  expect(document.querySelector('.oa-article-thumb img')).toBeTruthy()
  expect(preview().querySelector('article img')).toBeNull()
  expect(document.body.textContent).not.toContain('正文显示封面')
})

it('历史图文保留正文封面，无头像时显示账号首字', async () => {
  await openDetail('历史图文', '')
  expect(preview().querySelector('.oa-phone-cover')).toBeTruthy()
  expect(preview().querySelector('footer b')?.textContent).toBe('测')
})
```

- [x] 在工作台运行 `npm run test -- ArticleDetail.test.tsx`，预期旧版缺少互动栏并错误插入草稿封面。
- [x] ContentPage 向三个列表传 `account={account}`，列表经弹窗原样传入 ArticleDetail。移除 ArticlePreview 的简版分支和 wechat 开关，始终渲染现有微信上下栏。DraftEditor 传同一账号。详情保留按篇重建的 section，旧封面字段仅在非草稿展示。

```tsx
const { nick_name: accountName, head_img: accountImage } = account
```

```tsx
const showCover = kind === '草稿' ? undefined : article?.show_cover_pic

<ArticlePreview article={article} path={path} account={account}
  cover={showCover === 1 ? previewCover(path, article) : undefined} />
```

- [x] 用 `classNames={{ body: article ? 'oa-detail-columns' : undefined }}` 在有文章时让 Modal 正文直接承载网格。整组信息和篇目位于左栏，手机跨两行。替换详情布局样式，清理旧简版手机头部，复用已有微信正文、页眉和页脚。

```css
.oa-detail-modal .ant-modal-container { display: flex; flex-direction: column; max-height: calc(100dvh - 48px); }
.oa-detail-modal .oa-detail-columns {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 399px;
  grid-template-rows: auto minmax(0, 1fr);
  gap: 12px 16px;
  height: 836px;
  min-height: 0;
}
.oa-detail-meta { max-height: 24vh; overflow-y: auto; border-block: 1px solid var(--ant-color-border-secondary); background: var(--sidebar); padding: 10px 12px; }
.oa-detail-side { min-width: 0; overflow-y: auto; padding-right: 6px; scrollbar-width: thin; }
.oa-detail-preview {
  grid-area: 1 / 2 / 3 / 3;
  position: relative;
  container-type: size;
  overflow: clip;
  background: var(--wash);
  border-radius: 10px;
  padding: 8px;
}
/* 375 × 812 阅读区加四周 4px 边框，整机缩放保持首屏排版。 */
.oa-detail-preview .oa-phone.oa-wechat {
  position: absolute;
  top: 50%;
  left: 50%;
  height: 820px;
  max-height: none;
  transform: translate(-50%, -50%) scale(min(1, tan(atan2(100cqw, 383px)), tan(atan2(100cqh, 820px))));
}
.oa-detail-preview .oa-phone-article { overscroll-behavior-y: contain; }
```

- [x] 在工作台运行 `npm run test -- ArticleDetail.test.tsx`，预期全部通过。再运行 `npm run typecheck && npm run lint && npm run test && npm run build`，预期退出码为 0。
- [x] 检查差异后在工作台运行 `git add src/pages/officialContent/{ArticleDetail.test.tsx,ArticleDetail.tsx,ContentPage.tsx,Drafts.tsx,Materials.tsx,Publications.tsx,DraftEditor.tsx,content.css} && git commit -m "fix: 微信图文详情按手机比例预览并独立滚动正文"`，随后在父仓提交计划、工作台代码地图和子模块指针，仅本地提交。
