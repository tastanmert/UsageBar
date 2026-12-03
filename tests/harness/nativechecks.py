from fixture import Fixture


class NativeChecks(Fixture):
    def test_legacy_lifecycle_reports_drift_without_full_source_instruction(self):
        self.hook_source()
        self.install()
        self.write(self.source / 'CLAUDE.md', 'changed instructions')
        event = {'hook_event_name': 'SessionStart', 'cwd': str(self.project), 'session_id': 'native-fixture'}
        result = self.run_cli('codex-hook', '--manifest', self.manifest_path, '--entry', 'lifecycle', input=event)
        text = result['hookSpecificOutput']['additionalContext']
        self.assertNotIn(str(self.source / 'CLAUDE.md'), text)
        self.assertIn('load relevant skills only when needed', text)
        self.assertIn('Drift observed', text)
        self.assertIn('Registration is not behavioral validation', text)
