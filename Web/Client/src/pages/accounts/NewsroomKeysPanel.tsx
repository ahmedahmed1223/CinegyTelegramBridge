import { Alert, Badge, Button, Checkbox, Code, CopyButton, Group, NativeSelect, Paper, SimpleGrid, Skeleton, Stack, Text, TextInput } from '@mantine/core'
import { modals } from '@mantine/modals'
import { IconCopy, IconKey, IconPencil, IconPlus } from '@tabler/icons-react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState, type FormEvent } from 'react'
import { api, errorCode, type Schemas } from '../../api/client'
import { messageFor } from '../../api/messages'
import { PageHeader } from '../../components/PageHeader'
import { formatDateTime } from '../../lib/time'

const queryKey = ['newsroom-api-keys'] as const
const sections = [
  ['urgent', 'العواجل'],
  ['bulletins', 'الموجز'],
  ['ticker', 'شريط الأخبار'],
] as const
const levels: Record<string, string> = {
  none: 'بلا وصول',
  read: 'قراءة',
  edit: 'قراءة وتحرير',
  air: 'قراءة وتحرير وبث',
}
const emptyPermissions = { urgent: 'none', bulletins: 'none', ticker: 'none' }
const errors: Record<string, string> = {
  integration_key_account: 'اختر حساب ويب فقط بدور مشغّل.',
  integration_key_invalid: 'أدخل اسمًا للمفتاح واختر الحساب.',
  integration_key_permissions: 'حدّد صلاحية قسم أو فعّل التقاط خرج البث.',
  integration_users_invalid: 'تحقّق من المعرّفات. يجب اختيار حساب مختلف لكل مستخدم.',
  integration_key_missing: 'أُلغي هذا المفتاح. حدّث القائمة.',
  integration_air_disabled: 'أوامر البث معطّلة من إعدادات المحطة.',
}
const describe = (code: string) => errors[code] ?? messageFor(code)

export function NewsroomKeysPanel({ accounts, onBack }: {
  accounts: readonly Schemas['WebAccountResponse'][]
  onBack: () => void
}) {
  const client = useQueryClient()
  const [creating, setCreating] = useState(false)
  const [editing, setEditing] = useState<Schemas['NewsroomKeyResponse'] | null>(null)
  const [label, setLabel] = useState('')
  const [username, setUsername] = useState('')
  const [permissions, setPermissions] = useState(emptyPermissions)
  const [capture, setCapture] = useState(false)
  const [userKey, setUserKey] = useState<Schemas['NewsroomKeyResponse'] | null>(null)
  const [links, setLinks] = useState<Schemas['NewsroomUsersRequest'] | null>(null)
  const [token, setToken] = useState<string | null>(null)
  const [working, setWorking] = useState(false)
  const [error, setError] = useState('')
  const keys = useQuery({
    queryKey,
    retry: false,
    queryFn: async ({ signal }) => {
      const { data, error, response } = await api.GET('/api/accounts/newsroom-keys', { signal })
      if (!data) throw new Error(describe(errorCode(error, response)))
      return data
    },
  })

  function openForm() {
    setLabel('')
    setUsername(accounts.length === 1 ? accounts[0].username : '')
    setPermissions(emptyPermissions)
    setCapture(false)
    setError('')
    setCreating(true)
  }

  function openPermissions(key: Schemas['NewsroomKeyResponse']) {
    const { urgent, bulletins, ticker, capture } = key.permissions
    setPermissions({ urgent, bulletins, ticker })
    setCapture(capture)
    setError('')
    setEditing(key)
  }

  async function saveKey(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    setWorking(true)
    setError('')
    try {
      const selected = { ...permissions, capture }
      if (editing) {
        const { data, error, response } = await api.PUT('/api/accounts/newsroom-keys/{id}/permissions', {
          params: { path: { id: editing.id } }, body: selected,
        })
        if (!data) throw new Error(describe(errorCode(error, response)))
        setEditing(null)
      } else {
        const { data, error, response } = await api.POST('/api/accounts/newsroom-keys', {
          body: { label: label.trim(), username, permissions: selected },
        })
        if (!data) throw new Error(describe(errorCode(error, response)))
        setToken(data.token)
        setCreating(false)
      }
      await client.invalidateQueries({ queryKey })
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : messageFor('bridge_unavailable'))
    } finally { setWorking(false) }
  }

  async function openUsers(key: Schemas['NewsroomKeyResponse']) {
    setError('')
    setWorking(true)
    try {
      const { data, error, response } = await api.GET('/api/accounts/newsroom-keys/{id}/users', {
        params: { path: { id: key.id } },
      })
      if (!data) throw new Error(describe(errorCode(error, response)))
      setUserKey(key)
      setLinks(data)
      setCreating(false)
      setToken(null)
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : messageFor('bridge_unavailable'))
    } finally { setWorking(false) }
  }

  async function saveUsers(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!userKey || !links) return
    setError('')
    setWorking(true)
    try {
      const { data, error, response } = await api.PUT('/api/accounts/newsroom-keys/{id}/users', {
        params: { path: { id: userKey.id } },
        body: links,
      })
      if (!data) throw new Error(describe(errorCode(error, response)))
      setUserKey(null)
      setLinks(null)
      await client.invalidateQueries({ queryKey })
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : messageFor('bridge_unavailable'))
    } finally { setWorking(false) }
  }

  function editLink(index: number, link: Schemas['NewsroomUserRequest']) {
    setLinks(current => current && {
      ...current, users: current.users.map((row, position) => position === index ? link : row),
    })
  }

  function confirmRevoke(key: Schemas['NewsroomKeyResponse']) {
    modals.openConfirmModal({
      title: 'إلغاء مفتاح API',
      children: <Text size="sm">سيفقد البرنامج الذي يستخدم «{key.label}» الوصول فورًا.</Text>,
      labels: { confirm: 'إلغاء المفتاح', cancel: 'رجوع' },
      confirmProps: { color: 'red' },
      onConfirm: async () => {
        setWorking(true)
        setError('')
        try {
          const { error, response } = await api.DELETE('/api/accounts/newsroom-keys/{id}', { params: { path: { id: key.id } } })
          if (!response.ok) throw new Error(describe(errorCode(error, response)))
          await client.invalidateQueries({ queryKey })
        } catch (failure) {
          setError(failure instanceof Error ? failure.message : messageFor('bridge_unavailable'))
        } finally { setWorking(false) }
      },
    })
  }

  const levelOptions = Object.entries(levels).map(([value, label]) => ({
    value, label, disabled: value === 'air' && !keys.data?.airEnabled,
  }))
  const formOpen = creating || !!editing || !!userKey || !!token
  const hasScope = capture || Object.values(permissions).some(level => level !== 'none')
  const canCreate = !!keys.data && !!accounts.length && !working

  return <Stack gap="lg">
    <PageHeader title="مفاتيح API" description="اربط برامج التحرير بحسابات الويب وحدّد صلاحيات كل مفتاح." actions={
      <Group gap="xs">
        <Button variant="default" disabled={working} onClick={onBack}>العودة إلى الحسابات</Button>
        {!formOpen && <Button leftSection={<IconPlus size={18} />} disabled={!canCreate}
          onClick={openForm}>مفتاح جديد</Button>}
      </Group>
    } />
    {error && <Alert color="red" role="alert">{error}</Alert>}
    {keys.isPending && <Skeleton h={88} aria-label="جارٍ تحميل مفاتيح API" />}
    {keys.error && <Alert color="red" role="alert">
      <Group justify="space-between">
        <Text size="sm">{keys.error.message}</Text>
        <Button variant="subtle" size="xs" onClick={() => void keys.refetch()}>إعادة المحاولة</Button>
      </Group>
    </Alert>}
    {!accounts.length && <Alert>أنشئ حساب «ويب فقط» بدور مشغّل من صفحة الحسابات لربطه بمفتاح.</Alert>}
    {(creating || editing) && keys.data && <Paper withBorder p="lg" radius="md" component="form" onSubmit={saveKey}>
      <Stack>
        {editing ? <Text fw={600}>صلاحيات مفتاح {editing.label}</Text> : <SimpleGrid cols={{ base: 1, sm: 2 }} spacing="sm">
          <TextInput label="اسم المفتاح" value={label} maxLength={80}
            onChange={event => setLabel(event.currentTarget.value)} required disabled={working} />
          <NativeSelect label="حساب التكامل" value={username} required disabled={working}
            data={[{ value: '', label: 'اختر حسابًا' }, ...accounts.map(account => ({
              value: account.username, label: account.displayName === account.username ? account.username :
                account.displayName + ' (' + account.username + ')',
            }))]} onChange={event => setUsername(event.currentTarget.value)} />
        </SimpleGrid>}
        <Stack gap="xs">
          <Text fw={600}>الصلاحيات</Text>
          <SimpleGrid cols={{ base: 1, sm: 3 }} spacing="sm">
            {sections.map(([section, title]) => <NativeSelect key={section} label={title} value={permissions[section]}
              disabled={working} data={levelOptions} onChange={event => {
                const value = event.currentTarget.value
                setPermissions(current => ({ ...current, [section]: value }))
              }} />)}
          </SimpleGrid>
          <Checkbox label="التقاط صورة من خرج البث" checked={capture} disabled={working}
            onChange={event => setCapture(event.currentTarget.checked)} />
          {!keys.data.airEnabled && <Text size="sm" c="dimmed">أوامر البث معطّلة من إعدادات المحطة.</Text>}
        </Stack>
        <Group justify="flex-end">
          <Button variant="default" disabled={working} onClick={() => {
            setCreating(false)
            setEditing(null)
            setError('')
          }}>رجوع</Button>
          <Button type="submit" loading={working} disabled={creating && (!label.trim() || !username || !hasScope)}>
            {editing ? 'حفظ الصلاحيات' : 'إنشاء المفتاح'}
          </Button>
        </Group>
      </Stack>
    </Paper>}
    {token && <Paper withBorder p="lg" radius="md">
      <Stack gap="sm">
        <Alert color="teal" icon={<IconKey size={18} />}>انسخ المفتاح واحفظه في خادم البرنامج المتصل. يظهر مرة واحدة.</Alert>
        <TextInput label="مفتاح API" dir="ltr" classNames={{ input: 'cgb-mono' }} value={token} readOnly autoComplete="off" />
        <Group justify="space-between">
          <Code dir="ltr">/api/integrations/newsroom/v1</Code>
          <Group gap="xs">
            <CopyButton value={token}>{({ copied, copy }) =>
              <Button leftSection={<IconCopy size={16} />} onClick={copy}>{copied ? 'تم النسخ' : 'نسخ المفتاح'}</Button>
            }</CopyButton>
            <Button variant="default" onClick={() => setToken(null)}>تم</Button>
          </Group>
        </Group>
      </Stack>
    </Paper>}
    {userKey && links && <Paper withBorder p="lg" radius="md" component="form" onSubmit={saveUsers}>
      <Stack>
        <Text fw={600}>حسابات البرنامج المتصل · {userKey.label}</Text>
        <Checkbox label="اشترط حسابًا مربوطًا لكل طلب" checked={links.requireExternalUser} disabled={working}
          onChange={event => setLinks({ ...links, requireExternalUser: event.currentTarget.checked })} />
        {links.users.map((link, index) => <Paper key={index} withBorder p="sm" radius="md">
          <Stack gap="xs">
            <SimpleGrid cols={{ base: 1, sm: 2 }} spacing="sm">
              <TextInput label="معرّف المستخدم في البرنامج المتصل" dir="ltr" value={link.subject} required
                maxLength={128} disabled={working} onChange={event => editLink(index, { ...link, subject: event.currentTarget.value })} />
              <NativeSelect label="حساب المشغّل في المحطة" value={link.username} required disabled={working}
                data={[{ value: '', label: 'اختر حسابًا' }, ...accounts.map(account => ({
                  value: account.username, label: account.displayName,
                }))]} onChange={event => editLink(index, { ...link, username: event.currentTarget.value })} />
            </SimpleGrid>
            <SimpleGrid cols={{ base: 1, sm: 3 }} spacing="sm">
              {sections.map(([section, title]) => <NativeSelect key={section} label={title} value={link.permissions[section]}
                data={levelOptions.filter((option, optionIndex) =>
                  option.value === link.permissions[section] || optionIndex <= Object.keys(levels).indexOf(userKey.permissions[section]))}
                disabled={working} onChange={event => editLink(index, {
                  ...link, permissions: { ...link.permissions, [section]: event.currentTarget.value },
                })} />)}
            </SimpleGrid>
            {userKey.permissions.capture && <Checkbox label="التقاط صورة من خرج البث"
              checked={!!link.permissions.capture} disabled={working} onChange={event => editLink(index, {
                ...link, permissions: { ...link.permissions, capture: event.currentTarget.checked },
              })} />}
            <Group justify="flex-end">
              <Button variant="subtle" color="red" size="xs" disabled={working}
                onClick={() => setLinks({ ...links, users: links.users.filter((_, position) => position !== index) })}>
                إزالة الربط
              </Button>
            </Group>
          </Stack>
        </Paper>)}
        <Group justify="space-between">
          <Button variant="light" disabled={working || links.users.length >= 100} onClick={() => setLinks({
            ...links, users: [...links.users, { subject: '', username: '', permissions: { ...emptyPermissions, capture: false } }],
          })}>ربط مستخدم</Button>
          <Group>
            <Button variant="default" disabled={working} onClick={() => { setUserKey(null); setLinks(null) }}>رجوع</Button>
            <Button type="submit" loading={working}>حفظ الحسابات</Button>
          </Group>
        </Group>
      </Stack>
    </Paper>}
    {keys.data && <Stack gap="xs">
      <Text fw={600}>المفاتيح النشطة</Text>
      {keys.data.keys.length === 0 && <Text size="sm" c="dimmed">لم تُنشأ مفاتيح API بعد.</Text>}
      {keys.data.keys.map(key => <Paper key={key.id} withBorder px="md" py="sm" radius="md">
        <Group justify="space-between" align="flex-start" gap="sm">
          <Stack gap={6}>
            <Group gap="xs"><Text fw={600}>{key.label}</Text><Badge variant="default"><bdi>{key.username}</bdi></Badge></Group>
            <Group gap="xs">
              {sections.filter(([section]) => key.permissions[section] !== 'none').map(([section, title]) =>
                <Badge key={section} variant="light" color={key.permissions[section] === 'air' ? 'orange' : 'blue'}>
                  {title} · {levels[key.permissions[section]]}
                </Badge>
              )}
            </Group>
            {key.permissions.capture && <Badge variant="light">التقاط خرج البث</Badge>}
            {!key.permissions.capture && sections.every(([section]) => key.permissions[section] === 'none') &&
              <Badge variant="default">بلا صلاحيات</Badge>}
            <Text size="xs" c="dimmed">{formatDateTime(key.createdAt)}</Text>
          </Stack>
          <Group gap="xs">
            <Button variant="light" size="xs" leftSection={<IconPencil size={16} />} disabled={working || formOpen}
              aria-label={'تعديل صلاحيات مفتاح ' + key.label} onClick={() => openPermissions(key)}>تعديل الصلاحيات</Button>
            <Button variant="light" size="xs" disabled={working || formOpen}
              onClick={() => void openUsers(key)}>الحسابات المرتبطة</Button>
            <Button variant="subtle" color="red" size="xs" disabled={working || formOpen}
              aria-label={'إلغاء مفتاح ' + key.label} onClick={() => confirmRevoke(key)}>إلغاء المفتاح</Button>
          </Group>
        </Group>
      </Paper>)}
    </Stack>}
  </Stack>
}
