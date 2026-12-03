import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SERVER = 'wx-component-pro-server'
ARCHIVE = Path('.claude/skills/sql-archive/scripts/archive-sql.sh')


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.root = self.home / 'workspace'
        self.server = self.root / SERVER
        self.remote = self.home / 'server.git'
        self.env = dict(os.environ, GIT_AUTHOR_NAME='Release test', GIT_COMMITTER_NAME='Release test',
                        GIT_AUTHOR_EMAIL='release@example.com', GIT_COMMITTER_EMAIL='release@example.com')
        self.git(self.home, 'init', '-q', '--bare', '-b', 'master', self.remote)
        seed = self.home / 'seed'
        self.git(self.home, 'clone', '-q', self.remote, seed)
        develop = seed / 'sqls/develop/develop.sql'
        develop.parent.mkdir(parents=True)
        develop.write_text('-- no DDL\n')
        (seed / 'cmd/admin-cli').mkdir(parents=True)
        (seed / 'cmd/admin-cli/execute_sql.go').touch()
        self.git(seed, 'add', 'sqls', 'cmd')
        self.git(seed, 'commit', '-qm', 'baseline')
        self.git(seed, 'push', '-q', 'origin', 'master')
        self.git(self.home, 'init', '-q', '-b', 'master', self.root)
        self.git(self.root, '-c', 'protocol.file.allow=always', 'submodule', 'add', '-q', self.remote, SERVER)
        self.git(self.root, 'commit', '-qm', 'workspace')
        parent_remote = self.home / 'workspace.git'
        self.git(self.home, 'init', '-q', '--bare', '-b', 'master', parent_remote)
        self.git(self.root, 'remote', 'add', 'origin', parent_remote)
        self.git(self.root, 'push', '-qu', 'origin', 'master')
        (self.root / 'scripts').mkdir()
        (self.root / ARCHIVE).parent.mkdir(parents=True)
        shutil.copyfile(ROOT / ARCHIVE, self.root / ARCHIVE)
        release = ROOT / 'scripts/server-release.sh'
        if release.exists():
            shutil.copyfile(release, self.root / 'scripts/server-release.sh')

    def run_command(self, cwd, *args, check=True, **kwargs):
        return subprocess.run(args, cwd=cwd, env=self.env, text=True, capture_output=True, check=check, **kwargs)

    def git(self, cwd, *args):
        return self.run_command(cwd, 'git', *args).stdout.strip()

    def release(self, *args, check=True):
        return self.run_command(self.root, 'bash', 'scripts/server-release.sh', *args, check=check)

    def test_release_tags_code_and_archives_only_current_ddl(self):
        no_version = self.release(check=False)
        self.assertIn('首次发布', no_version.stderr)
        dry_run = self.release('--version', '0.0.10')
        self.assertIn('v0.0.10-', dry_run.stdout)
        self.assertEqual(self.git(self.server, 'tag'), '')
        self.release('--version', '0.0.10', '--execute')
        first = self.git(self.server, 'tag')
        self.assertRegex(first, r'^v0\.0\.10-\d{8}$')
        self.assertEqual(self.git(self.remote, 'cat-file', '-t', first), 'tag')
        self.assertFalse((self.server / 'sqls/release/v0.0.10.sql').exists())

        (self.server / 'sqls/develop/develop.sql').write_text('CREATE TABLE IF NOT EXISTS t (id BIGINT);\n')
        self.git(self.server, 'commit', '-qam', 'new DDL')
        self.release('--execute')
        second = self.git(self.server, 'tag', '--list', 'v0.0.20-*')
        self.assertIn('CREATE TABLE', self.git(self.remote, 'show', f'{second}:sqls/release/v0.0.20.sql'))
        self.assertIn('CREATE TABLE', self.git(self.remote, 'show', f'{second}:sqls/full/v0.0.20.sql'))
        self.assertNotIn('CREATE TABLE IF NOT EXISTS', self.git(self.remote, 'show', f'{second}:sqls/develop/develop.sql'))
        self.assertEqual(self.git(self.root, 'rev-parse', f'origin/master:{SERVER}'), self.git(self.server, 'rev-parse', 'HEAD'))
        checkout = self.home / 'jenkins'
        self.git(self.home, 'init', '-q', checkout)
        ref = f'refs/tags/{second}'
        self.git(checkout, 'fetch', '--no-tags', self.remote, f'{ref}:{ref}')
        self.git(checkout, 'checkout', '-q', '--detach', ref)
        self.assertEqual(self.git(checkout, 'rev-parse', 'HEAD'), self.git(self.server, 'rev-parse', 'HEAD'))
        again = self.release('--version', '0.0.20', '--execute', check=False)
        self.assertNotEqual(again.returncode, 0)
        self.assertEqual(self.git(self.remote, 'tag', '--list', 'v0.0.20-*'), second)

    def test_release_retries_same_tag_after_rejected_push(self):
        develop = self.server / 'sqls/develop/develop.sql'
        develop.write_text('/* new table */ CREATE TABLE IF NOT EXISTS t (id BIGINT);\n')
        self.git(self.server, 'commit', '-qam', 'new DDL')
        hook = self.remote / 'hooks/pre-receive'
        hook.write_text('#!/bin/sh\nexit 1\n')
        hook.chmod(0o755)
        result = self.release('--version', '0.0.20', '--execute', check=False)
        self.assertNotEqual(result.returncode, 0)
        tag = self.git(self.server, 'tag')
        self.assertRegex(tag, r'^v0\.0\.20-\d{8}$')
        self.assertEqual(self.git(self.remote, 'tag'), '')
        hook.write_text('#!/bin/sh\nexit 0\n')
        self.release('--execute')
        self.assertEqual(self.git(self.remote, 'tag'), tag)
        self.assertIn('CREATE TABLE', self.git(self.remote, 'show', f'{tag}:sqls/release/v0.0.20.sql'))

    def test_deploy_orders_sql_and_skips_by_version_and_only_admin(self):
        shutil.copytree(ROOT / SERVER / 'scripts', self.server / 'scripts')
        sql = self.server / 'sqls/release/v0.0.20.sql'
        sql.parent.mkdir()
        sql.write_text('CREATE TABLE IF NOT EXISTS t (id BIGINT);\n')
        self.git(self.server, 'add', 'sqls', 'scripts')
        self.git(self.server, 'commit', '-qm', 'deploy fixture')
        for tag in ('v0.0.20-20261203', 'v0.0.30-20261203'):
            self.git(self.server, 'tag', '-am', tag, tag)
        self.git(self.server, 'tag', 'v0.0.40-20261203')
        self.git(self.server, 'tag', '-am', 'another revision', 'v0.0.50-20261203', 'HEAD^')
        self.git(self.server, 'tag', '-am', 'invalid date', 'v0.0.60-20260231')

        mock = self.home / 'mock'
        mock.mkdir()
        trace = self.home / 'trace'
        env_file = self.home / '.env'
        env_file.write_text('CONFIG_ENCRYPTION_KEY=test\nDB_NAME=first\nDB_NAME=sample\n')
        deployment = self.home / 'deployment'
        deployment.mkdir()
        (deployment / '.env.host').write_text('DB_NAME="${DB_NAME}_host"\n')
        self.env.update(PATH=f'{mock}:{self.env["PATH"]}', TRACE=str(trace), TMPDIR=str(self.home), wxc_server_host='first,second',
                        wxc_deploy_path=str(deployment), wxc_env_file=str(env_file))
        for name, contents in {
            'go': '''while [ "$1" != -o ]; do shift; done
mkdir -p "$(dirname "$2")"
cat >"$2" <<'CLI'
#!/usr/bin/env bash
set -eu
[ "$1" = execute-sql ] && [ "$2" = --file ]
grep -q '^CREATE TABLE' "$3"
[ "$DB_NAME" = sample_host ]
exit "$SQL_EXIT"
CLI
chmod +x "$2"
''',
            'ssh': '''case "$*" in
  *"bash -s") cat >/dev/null; echo absent ;;
  *"bash -c"*)
    printf 'sql %s\\n' "$4" >>"$TRACE"
    cat >"$TRACE.tar"
    tar -tf "$TRACE.tar" >>"$TRACE"
    bash -c "${!#}" <"$TRACE.tar"
    ;;
  *) echo deploy >>"$TRACE" ;;
esac
''',
            'rsync': 'echo rsync >>"$TRACE"\n',
        }.items():
            path = mock / name
            path.write_text(f'#!/usr/bin/env bash\nset -eu\n{contents}')
            path.chmod(0o755)

        def deploy(tag, sql_exit='0', only_admin='0'):
            trace.write_text('')
            self.env.update(wxc_tag=tag, SQL_EXIT=sql_exit, ONLY_ADMIN=only_admin)
            result = self.run_command(self.server, 'bash', 'scripts/deploy.sh', check=False)
            return result, trace.read_text().splitlines()

        result, steps = deploy('v0.0.20-20261203')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('release.sql', steps)
        self.assertIn('.env', steps)
        self.assertEqual(sum(line.startswith('sql ') for line in steps), 1)
        self.assertIn('first', steps[0])
        self.assertLess(steps.index('release.sql'), steps.index('rsync'))
        result, steps = deploy('v0.0.20-20261203', sql_exit='1')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('deploy', steps)
        self.assertNotIn('rsync', steps)
        for tag, admin in [('v0.0.20-20261203', '1'), ('v0.0.30-20261203', '0')]:
            result, steps = deploy(tag, only_admin=admin)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn('release.sql', steps)
            self.assertIn('rsync', steps)
        for tag in ('v0.0.40-20261203', 'v0.0.50-20261203', 'v0.0.60-20260231'):
            result, steps = deploy(tag)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(steps, [])


if __name__ == '__main__':
    unittest.main()
