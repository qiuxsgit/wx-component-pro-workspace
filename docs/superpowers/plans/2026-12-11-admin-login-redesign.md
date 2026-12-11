# 管理端登录页改版开发计划

> 执行时使用 subagent-driven-development 或 executing-plans，逐项核对。完成 Claude 联合评审并选定执行方式后再实施。

**目标** 将管理端 `/login` 改为贯穿式双栏布局，右侧使用 368 px 紧凑登录卡片，左侧展示平台品牌及已确认的主视觉。

**架构** 由 `AppRoutes` 将已解析的品牌与主题传给 `LoginPage`。页面继续复用 `RequireAnonymous`、`useLogin`、原有 schema 和表单原语。页面样式和主视觉资源放在 `features/auth`，通过 Vite 打包。

**技术栈** Node 20.19.4、React 19、TypeScript、Vite、Tailwind 4、React Hook Form、Zod、Vitest。

## 通用约束

- 在当前工作区和管理端子仓的 `develop` 上执行。开始前检查两处 `git status`，仅纳入本次相关文件。
- 左右保持桌面双栏，左区铺满，只有一条贯穿页面的 1 px 分隔线。右侧卡片最大宽度 368 px，输入框和提交按钮约 40 px。
- 页面 UI 颜色从 `styles/tokens.css` 的结构色、交互色和错误色取得。品牌图标和装饰插图使用各自的原始资产。
- 沿用平台已发布的图标和名称、现有外观偏好、初始化入口、登录 API 和回跳。找回密码仅预留禁用按钮。
- 验收以 1440 × 900 和 1024 × 680 的浅色及深色桌面窗口为准。

[设计说明](../specs/2026-12-11-admin-login-redesign-design.md)

### Task 1: 完成管理端登录页

| 文件 | 内容 |
| --- | --- |
| `wx-component-pro-admin/src/app/router.tsx` | 向登录页传入品牌和主题，用同一个图标失败回退回调连接登录页和管理端外壳。 |
| `wx-component-pro-admin/src/features/auth/LoginPage.tsx` | 渲染品牌、主题控件、紧凑卡片和原有登录表单。 |
| `wx-component-pro-admin/src/features/auth/login-page.css` | 页面专用布局、明暗表面和插图定位。 |
| `wx-component-pro-admin/src/features/auth/login-illustration.webp` | 从已确认的透明原图导出并打包。 |
| `wx-component-pro-admin/src/app/boot.test.tsx` | 更新引导测试的登录标题，核对品牌、表单及状态接入。 |
| `wx-component-pro-admin/src/features/platform/PlatformAdminUsersPage.test.tsx` | 同步重置本人密码后的登录页标题断言。 |
| `docs/code-map/admin.md` | 补记登录路由复用的品牌与主题以及同目录视觉资源。 |

#### 1. 更新现有引导断言并加回归验证

- [ ] 将引导测试和重置本人密码测试中的「登录 wx-component-pro 管理端」文本断言改成 `await screen.findByRole('heading', { name: '管理员登录' })`。未登录入口用以下断言核对缺省品牌与密码占位。

```tsx
const brand = screen.getByRole('group', { name: '平台品牌' })
expect(within(brand).getByText('微信第三方平台')).toBeVisible()
expect(brand.querySelector('img')).toHaveAttribute('src', brandMark)
expect(screen.getByRole('button', { name: '忘记密码' })).toBeDisabled()
expect(screen.getByLabelText('密码')).toHaveAttribute('autocomplete', 'current-password')
expect(screen.queryByText(/HttpOnly/)).not.toBeInTheDocument()
```

- [ ] 将 `fireEvent` 加入 `@testing-library/react` 的现有导入。在「登录页使用公开站配置的 PNG favicon」测试中让 `/api/public/v1/site` 同时返回 `platform_name: '栖岸测试平台'` 和原有的 `icon_url`。保留原 favicon 断言，在原断言之后、`finally` 之前加入以下片段，覆盖从预加载成功到页面图标报错后的共享回退。

```tsx
const brand = screen.getByRole('group', { name: '平台品牌' })
expect(await within(brand).findByText('栖岸测试平台')).toBeVisible()
const brandImage = brand.querySelector('img')!
await waitFor(() => expect(brandImage).toHaveAttribute('src', 'https://gfs.example.com/brand.png'))
fireEvent.error(brandImage)
await waitFor(() => expect(brandImage).toHaveAttribute('src', brandMark))
expect(icon).toHaveAttribute('href', brandMark)
```

- [ ] 更新现有图标加载失败测试，保留侧栏用例，并对登录页执行同一失败场景。现有描述块中的 `stubImage('error')` 可以直接复用。

```tsx
it('已配置的图标加载失败时，登录页使用内置图标', async () => {
  const brokenIcon = 'https://gfs.example.com/unavailable.png'
  const requested = stubImage('error')
  stubApi({
    '/setup/status': { initialized: true },
    '/auth/me': 401,
    '/api/public/v1/site': { platform_name: '栖岸测试平台', icon_url: brokenIcon },
  })

  renderAt('/login')

  const brand = await screen.findByRole('group', { name: '平台品牌' })
  await waitFor(() => expect(requested).toHaveBeenCalledWith(brokenIcon))
  expect(brand.querySelector('img')).toHaveAttribute('src', brandMark)
  expect(within(brand).getByText('栖岸测试平台')).toBeVisible()
})
```

- [ ] 在引导测试中增加下面的提交验证。它覆盖初始焦点、Tab 顺序、空字段提示、禁用占位按钮和限流文案。

```tsx
it('键盘登录时就地显示空字段与限流提示', async () => {
  const user = userEvent.setup()
  stubApi({ '/setup/status': { initialized: true }, '/auth/me': 401, '/auth/login': 429 })

  renderAt('/login')

  const username = await screen.findByLabelText('用户名')
  const password = screen.getByLabelText('密码')
  const submit = screen.getByRole('button', { name: '登录' })
  expect(username).toHaveFocus()
  await user.tab()
  expect(password).toHaveFocus()
  await user.tab()
  expect(submit).toHaveFocus()
  await user.keyboard('{Enter}')
  expect(await screen.findByText('请填写用户名')).toBeVisible()
  expect(screen.getByText('请填写密码')).toBeVisible()
  expect(username).toHaveAttribute('aria-invalid', 'true')
  expect(password).toHaveAttribute('aria-invalid', 'true')

  await waitFor(() => expect(username).toHaveFocus())
  await user.keyboard('ops')
  await user.tab()
  await user.keyboard('demo-password')
  await user.tab()
  expect(submit).toHaveFocus()
  await user.keyboard('{Enter}')

  expect(await screen.findByRole('alert')).toHaveTextContent('尝试次数过多，请稍后再试。')
  expect(submit).toBeEnabled()
})
```

- [ ] 在管理端子仓运行 `npm run test -- src/app/boot.test.tsx`。预期改版相关断言因旧标题、品牌区域及文案缺失而失败。其它用例应通过。

#### 2. 接入路由已有的品牌和外观

- [ ] 在 `AppRoutes` 内定义 `const onBrandIconError = () => setLoadedIcon(undefined)`。将 `ProtectedLayout` 现有内联回调改为 `onBrandIconError={onBrandIconError}`，登录路由替换为以下内容。沿用现有图标预加载、favicon 写入和 `RequireAnonymous` 包装。

```tsx
<Route
  path="/login"
  element={
    <RequireAnonymous>
      <LoginPage
        brandName={brandName}
        brandIcon={brandIcon}
        onBrandIconError={onBrandIconError}
        theme={theme}
        onThemeChange={changeTheme}
      />
    </RequireAnonymous>
  }
/>
```

#### 3. 导出主视觉

- [ ] 从父仓根目录运行以下命令。素材为视觉伴侣里已确认的蓝银色玻璃插图。成品必须随管理端代码一同进入子仓，构建时从 `features/auth` 读取成品。

```bash
uv run --no-project --with pillow -- python -c '
import sys
from PIL import Image
with Image.open(sys.argv[1]) as source:
    image = source.convert("RGBA")
    image.thumbnail((1400, 1000), Image.Resampling.LANCZOS)
    image.save(sys.argv[2], "WEBP", quality=88, method=6)
    with Image.open(sys.argv[2]) as exported:
        assert exported.mode == "RGBA"
        assert exported.getchannel("A").getextrema()[0] == 0
' .superpowers/brainstorm/78503-1796963688/content/login-glass-sculpture.png \
  wx-component-pro-admin/src/features/auth/login-illustration.webp
ls -lh wx-component-pro-admin/src/features/auth/login-illustration.webp
```

#### 4. 实现登录页和专用样式

- [ ] 在 `LoginPage.tsx` 用 `LockKeyhole` 和 `Sun`（从 `lucide-react` 导入）、`brandMark`（同 `AppShell`）、`Theme` 类型和同目录 `login-illustration.webp` 替换原 `Mono`、`CardHeader`、`CardTitle`、`CardContent` 的导入。保留 `Card`、`Alert`、`Button`、`Input`、`Label`、`FieldError` 和其余表单与 API 导入，新增 `import './login-page.css'`。保留文件中的 `schema` 和 `Values`。函数改为以下实现。

```tsx
type LoginPageProps = {
  brandName: string
  brandIcon?: string
  onBrandIconError: () => void
  theme: Theme
  onThemeChange: (theme: Theme) => void
}

export function LoginPage({
  brandName, brandIcon, onBrandIconError, theme, onThemeChange,
}: LoginPageProps) {
  const {
    register,
    handleSubmit,
    formState: { errors },
  } = useForm<Values>({
    resolver: zodResolver(schema),
    defaultValues: { username: '', password: '' },
  })
  const login = useLogin()
  const err = login.error
  const rateLimited = err instanceof ApiError && err.code === 429

  return (
    <main className="login-page">
      <div className="login-brand">
        <div role="group" aria-label="平台品牌" className="flex min-w-0 items-center gap-3 font-semibold">
          <img
            src={brandIcon ?? brandMark}
            alt=""
            width={36}
            height={36}
            className="size-9 shrink-0 rounded-lg object-contain"
            onError={brandIcon ? onBrandIconError : undefined}
          />
          <span className="min-w-0 break-words">{brandName}</span>
        </div>
        <div>
          <p className="text-[clamp(2.125rem,4.1vw,4.375rem)] leading-tight font-semibold tracking-tight">
            微信服务商管理
          </p>
          <p className="mt-3 text-[15px] text-muted">管理客户工作空间与已授权的微信账号。</p>
        </div>
        <div className="login-art" aria-hidden="true">
          <img src={loginIllustration} alt="" className="absolute inset-0 h-full w-full object-contain" />
        </div>
      </div>

      <div className="relative grid min-w-0 place-items-center px-7 py-[4.5rem]">
        <div className="absolute top-8 right-8 flex items-center gap-1.5 rounded-lg border border-border-strong px-2 py-1 text-xs text-muted">
          <Sun className="size-4" aria-hidden="true" />
          <select
            aria-label="外观"
            className="cursor-pointer bg-bg py-1 text-muted"
            value={theme}
            onChange={(event) => onThemeChange(event.target.value as Theme)}
          >
            <option value="light">浅色</option>
            <option value="dark">深色</option>
            <option value="system">跟随系统</option>
          </select>
        </div>

        <Card className="login-card w-full max-w-[368px] rounded-[17px] px-6 pt-6 pb-[26px]">
          <div className="mb-[22px] flex items-center gap-2.5">
            <span className="grid size-[34px] shrink-0 place-items-center rounded-lg border border-border-strong bg-raised text-muted">
              <LockKeyhole className="size-4" aria-hidden="true" />
            </span>
            <h1 className="text-[25px] leading-tight font-semibold">管理员登录</h1>
          </div>
          <form className="grid gap-3.5" onSubmit={handleSubmit((values) => login.mutate(values))}>
            <div>
              <Label htmlFor="username">用户名</Label>
              <Input
                id="username"
                className="login-input mt-1.5 h-10"
                autoComplete="username"
                autoFocus
                aria-invalid={Boolean(errors.username)}
                aria-describedby={errors.username ? 'login-username-error' : undefined}
                {...register('username')}
              />
              {errors.username && <div id="login-username-error"><FieldError message={errors.username.message} /></div>}
            </div>

            <div>
              <Label htmlFor="password">密码</Label>
              <Input
                id="password"
                type="password"
                className="login-input mt-1.5 h-10"
                autoComplete="current-password"
                aria-invalid={Boolean(errors.password)}
                aria-describedby={errors.password ? 'login-password-error' : undefined}
                {...register('password')}
              />
              {errors.password && <div id="login-password-error"><FieldError message={errors.password.message} /></div>}
              <button type="button" disabled className="mt-1.5 block text-xs font-medium text-muted opacity-75">
                忘记密码
              </button>
            </div>

            {/* 401 使用服务端统一文案，避免通过提示区分用户名不存在与密码错误。 */}
            {err && (
              <Alert tone="bad" className="px-3 py-2">
                {rateLimited ? '尝试次数过多，请稍后再试。' : errorMessage(err)}
              </Alert>
            )}
            <Button type="submit" size="lg" className="w-full" disabled={login.isPending}>
              {login.isPending ? '登录中…' : '登录'}
            </Button>
          </form>
        </Card>
      </div>
    </main>
  )
}
```

- [ ] 新建 `login-page.css`。主题只替换登录页专用的局部衍生变量。插图在品牌列网格的最后一行内缩放，避免在较矮窗口盖住标题。

```css
.login-page {
  --login-hero: color-mix(in srgb, var(--surface-raised) 80%, var(--surface));
  --login-hero-light: var(--surface);
  --login-divider: color-mix(in srgb, var(--border-strong) 46%, var(--border));
  --login-grid: color-mix(in srgb, var(--border-strong) 45%, transparent);
  --login-card-top: var(--surface);
  --login-card-edge: var(--border);
  --login-input-fill: color-mix(in srgb, var(--surface) 62%, var(--bg));
  --login-shadow: color-mix(in srgb, var(--text) 12%, transparent);

  display: grid;
  grid-template-columns: minmax(0, 53fr) minmax(0, 47fr);
  min-height: 100dvh;
  background: var(--bg);
}

:root[data-theme='dark'] .login-page {
  --login-hero: color-mix(in srgb, var(--surface-raised) 82%, var(--bg));
  --login-hero-light: color-mix(in srgb, var(--surface-raised) 86%, var(--text-muted));
  --login-divider: color-mix(in srgb, var(--border-strong) 82%, var(--text-muted));
  --login-grid: color-mix(in srgb, var(--text-muted) 20%, transparent);
  --login-card-top: color-mix(in srgb, var(--surface-raised) 97%, var(--text));
  --login-card-edge: color-mix(in srgb, var(--border-strong) 85%, var(--text-muted));
  --login-input-fill: var(--surface);
  --login-shadow: color-mix(in srgb, var(--bg) 70%, transparent);
}

.login-brand {
  display: grid;
  grid-template-rows: auto auto minmax(180px, 1fr);
  gap: clamp(28px, 8vh, 75px);
  min-width: 0;
  isolation: isolate;
  overflow: hidden;
  padding: 36px clamp(34px, 4.6vw, 76px) 38px;
  border-right: 1px solid var(--login-divider);
  background: radial-gradient(ellipse at 64% 63%, var(--login-hero-light), transparent 66%), var(--login-hero);
}

.login-art {
  position: relative;
  margin-inline: -6%;
}

.login-art::before,
.login-art::after {
  position: absolute;
  z-index: -1;
  content: '';
}

.login-art::before {
  inset: -12% -6% -10%;
  background-image: linear-gradient(var(--login-grid) 1px, transparent 1px),
    linear-gradient(90deg, var(--login-grid) 1px, transparent 1px);
  background-size: 42px 42px;
  mask-image: radial-gradient(ellipse at 60% 65%, black 4%, transparent 73%);
}

.login-art::after {
  inset: 14% 4% 4%;
  border: 1px solid var(--login-grid);
  border-radius: 50%;
  transform: rotate(-21deg);
}

.login-art img {
  filter: drop-shadow(0 20px 27px var(--login-shadow));
}

.login-page .login-card {
  border-color: var(--login-card-edge);
  background: linear-gradient(153deg, var(--login-card-top), var(--surface) 82%);
  box-shadow: 0 20px 56px -24px var(--login-shadow);
}

.login-page .login-input {
  background: var(--login-input-fill);
}

:root[data-theme='dark'] .login-page .login-input:not([aria-invalid='true']):not(:focus-visible) {
  border-color: var(--login-divider);
}
```

#### 5. 验证、更新导航和提交

- [ ] 在管理端子仓用 `nvm use` 选 Node 20.19.4，依次执行 `npm run test -- src/app/boot.test.tsx`、`npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。预期全部退出码为 0。
- [ ] 执行 `npm run dev -- --host 127.0.0.1`，在实际 `/login` 用 1440 × 900 和 1024 × 680 的浏览器视口检查浅色、深色。对照视觉伴侣的 `login-divider-light.png` 和 `login-divider-dark.png`，比对时扣除截图上方的伴侣工具栏，检查竖线、品牌、插图、卡片及预留按钮。检查深色输入框的键盘焦点和两个输入框的自动填充属性。
- [ ] 在可用的本地后端或浏览器请求桩中验证会话与错误状态。未初始化访问 `/login` 跳 `/setup`。未登录打开 `/platform/settings` 跳 `/login`，登录成功回到设置。凭据错误保持服务端统一提示，429 显示简明文案。慢响应时按钮显示「登录中…」且禁用，键盘跳过「忘记密码」。在 1024 × 680 下显示错误时，提示仍在卡片内，卡片与外观控件留有间距。
- [ ] 在登录页选择「跟随系统」，模拟系统浅色与深色切换，核对 `document.documentElement.dataset.theme` 相应变为 `light` 和 `dark`。登录后确认偏好延续，刷新页面后再检查一次。
- [ ] 在 `docs/code-map/admin.md` 的 `/login` 路由行补充 `同目录 login-page.css / login-illustration.webp，复用 AppRoutes 的平台品牌和主题`。本次仅补记现有页面的局部资源和属性，接口、路由和业务域结构沿用现状。用 `git diff --check` 检查已跟踪文件。新建 CSS 用 `git diff --no-index --check /dev/null src/features/auth/login-page.css` 检查，正常有新增内容时退出码为 1 且无空白错误输出。
- [ ] 若本次执行策略包含提交，进管理端子仓显式暂存上表的六个子仓路径，运行 `git diff --cached --check`，提交 `feat: 改版管理端登录页`。随后在父仓暂存管理端子模块指针、`docs/code-map/admin.md` 和本计划文件，检查 `git diff --cached --check` 后提交 `chore: bump wx-component-pro-admin 指针至登录页改版`。父仓推送策略随子仓。

## Claude 联合评审

2026-12-11，Claude 对设计文档、开发计划、现有代码摘要及明暗两张定稿截图进行了联合评审，结论为无实施阻塞项。

- 已确认测试依赖和导入、现有角色与尺寸、主题令牌和源图均可用。试导出的 WebP 为 1400 × 933，约 188 KiB，保留透明通道。
- 已在计划中保留深色输入框的焦点边框，补齐图标渲染失败、空字段和键盘路径验证，并明确提交期间、跟随系统和登录后外观偏好的验收步骤。
- HTTPS 及 Secure Cookie 排障说明已在管理端 README 中。登录错误继续使用服务端统一文案。平台公开配置加载期间沿用现有的默认品牌行为。
