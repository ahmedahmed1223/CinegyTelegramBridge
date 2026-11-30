import { Alert, Badge, Button, Code, CopyButton, Group, NativeSelect, Paper, SimpleGrid, Skeleton, Stack, Text, TextInput } from '@mantine/core'
import { modals } from '@mantine/modals'
import { IconCopy, IconKey, IconPlus } from '@tabler/icons-react'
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
  integration_key_permissions: 'حدّد صلاحية لقسم واحد على الأقل.',
  integration_air_disabled: 'أوامر البث معطّلة من إعدادات المحطة.',
}
const describe = (code: string) => errors[code] ?? messageFor(code)

export function NewsroomKeysPanel({ accounts, onBack }: {
  accounts: readonly Schemas['WebAccountResponse'][]
  onBack: () => void
}) {
  const client = useQueryClient()
  const [creating, setCreating] = useState(false)
  const [label, setLabel] = useState('')
  const [username, setUsername] = useState('')
  const [permissions, setPermissions] = useState(emptyPermissions)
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
    setError('')
    setCreating(true)
  }

  async function create(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    setWorking(true)
    setError('')
    try {
      const { data, error, response } = await api.POST('/api/accounts/newsroom-keys', {
        body: { label: label.trim(), username, permissions },
      })
      if (!data) throw new Error(describe(errorCode(error, response)))
      setToken(data.token)
      setCreating(false)
      await client.invalidateQueries({ queryKey })
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : messageFor('bridge_unavailable'))
    } finally { setWorking(false) }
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
  const canCreate = !!keys.data && !!accounts.length && !working

  return <Stack gap="lg">
    <PageHeader title="مفاتيح API" description="اربط برامج التحرير بحسابات الويب وحدّد صلاحيات كل مفتاح." actions={
      <Group gap="xs">
        <Button variant="default" disabled={working} onClick={onBack}>العودة إلى الحسابات</Button>
        {!creating && !token && <Button leftSection={<IconPlus size={18} />} disabled={!canCreate}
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
    {creating && keys.data && <Paper withBorder p="lg" radius="md" component="form" onSubmit={create}>
      <Stack>
        <SimpleGrid cols={{ base: 1, sm: 2 }} spacing="sm">
          <TextInput label="اسم المفتاح" value={label} maxLength={80}
            onChange={event => setLabel(event.currentTarget.value)} required disabled={working} />
          <NativeSelect label="حساب التكامل" value={username} required disabled={working}
            data={[{ value: '', label: 'اختر حسابًا' }, ...accounts.map(account => ({
              value: account.username, label: account.displayName === account.username ? account.username :
                account.displayName + ' (' + account.username + ')',
            }))]} onChange={event => setUsername(event.currentTarget.value)} />
        </SimpleGrid>
        <Stack gap="xs">
          <Text fw={600}>الصلاحيات</Text>
          <SimpleGrid cols={{ base: 1, sm: 3 }} spacing="sm">
            {sections.map(([section, title]) => <NativeSelect key={section} label={title} value={permissions[section]}
              disabled={working} data={levelOptions} onChange={event => {
                const value = event.currentTarget.value
                setPermissions(current => ({ ...current, [section]: value }))
              }} />)}
          </SimpleGrid>
          {!keys.data.airEnabled && <Text size="sm" c="dimmed">أوامر البث معطّلة من إعدادات المحطة.</Text>}
        </Stack>
        <Group justify="flex-end">
          <Button variant="default" disabled={working} onClick={() => setCreating(false)}>رجوع</Button>
          <Button type="submit" loading={working}
            disabled={!label.trim() || !username || Object.values(permissions).every(level => level === 'none')}>
            إنشاء المفتاح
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
            <Text size="xs" c="dimmed">{formatDateTime(key.createdAt)}</Text>
          </Stack>
          <Button variant="subtle" color="red" size="xs" disabled={working}
            aria-label={'إلغاء مفتاح ' + key.label} onClick={() => confirmRevoke(key)}>إلغاء المفتاح</Button>
        </Group>
      </Paper>)}
    </Stack>}
  </Stack>
}
