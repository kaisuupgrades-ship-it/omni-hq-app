#!/usr/bin/env python3
"""[omni] Stand-in gateway for the App Store screenshots (.github/workflows/appstore-shots.yml).

The transcript fixture (transcript-gateway.py) with Omni's demo names instead of the fixture's test labels, and two
chat presets of everyday business work: `appstore-email` (a follow-up email draft) and `appstore-week` (the week at
a glance, overdue invoices). Every name, company, address and amount is invented. Loopback only.
"""
import importlib.util
import pathlib

_spec = importlib.util.spec_from_file_location('appstore_transcript', pathlib.Path(__file__).with_name('transcript-gateway.py'))
tg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(tg)
base = tg.base

# Exact string values the fixture shows on screen -> what a client would see (whole values only, never substrings).
RENAME = {
    'Hermes': 'Omni Demo',
    'Sam': 'Sales Desk',
    'Bot Chat': 'Client follow-up',
    'Synthetic voice QA': 'Your business assistant',
    'fixture-model': 'claude-sonnet-5',
    'Fixture Model': 'Claude Sonnet 5',
    'Fixture': 'Anthropic',
    'fixture': 'anthropic',
}


def clean(value):
    if isinstance(value, str):
        return RENAME.get(value, value)
    if isinstance(value, list):
        return [clean(v) for v in value]
    if isinstance(value, dict):
        return {k: clean(v) for k, v in value.items()}
    return value


_rpc = base.rpc
def rpc(method, params):
    return clean(_rpc(method, params))
base.rpc = rpc
if getattr(base, 'voice', None) is not None and getattr(base.voice, 'rpc', None) is _rpc:
    base.voice.rpc = rpc

_handler = base.handler
def handler(gateway):
    parent = _handler(gateway)

    class Handler(parent):
        def reply(self, status, body=None, *args, **kwargs):
            return super().reply(status, clean(body) if not self.path.startswith('/__fixture') else body, *args, **kwargs)
    return Handler
base.handler = handler

tg.PRESETS['appstore-email'] = [
    {'role': 'user', 'content': 'Can you draft a follow-up to Dana at Brightline Plumbing about the quote we sent Tuesday? '
                                'Short and friendly.'},
    {'role': 'assistant', 'content': "Here's a draft:\n\n**Subject:** Following up on your quote\n\nHi Dana,\n\n"
                                     "Just checking in on the quote we sent Tuesday for the water heater replacement. "
                                     "Happy to answer any questions or adjust the scope.\n\n"
                                     "If it works for you, we can get you on the schedule as early as next Thursday.\n\n"
                                     "Thanks,\nAlex\n\nWant me to add the quote total or make it more formal?"},
    {'role': 'user', 'content': 'Add the total, $2,480, and get it ready to send.'},
    {'role': 'assistant', 'content': "Done. It's ready for you to approve:\n\n- **To:** dana@example.com\n"
                                     "- **Subject:** Following up on your quote\n- **Total:** $2,480\n\n"
                                     "Nothing goes out until you tap Approve."},
]
tg.PRESETS['appstore-week'] = [
    {'role': 'user', 'content': "What's on my plate this week?"},
    {'role': 'assistant', 'content': "Here's your week at a glance:\n\n| Day | What | Time |\n|---|---|---|\n"
                                     "| Mon | Team stand-up | 9:00 AM |\n| Tue | Site visit, Oak Street | 1:30 PM |\n"
                                     "| Wed | Payroll review | 11:00 AM |\n| Thu | Call with Brightline | 3:00 PM |\n"
                                     "| Fri | Weekly numbers recap | 4:00 PM |\n\n"
                                     "**Heads-up:** 3 invoices are past due ($4,150 total). Want me to draft reminders?"},
    {'role': 'user', 'content': 'Yes, draft them.'},
    {'role': 'assistant', 'content': "Drafted three polite reminders for your review:\n\n"
                                     "1. **Maple Grove HOA** · $1,900 · 12 days late\n"
                                     "2. **Riverside Dental** · $1,350 · 8 days late\n"
                                     "3. **Hillcrest Cafe** · $900 · 5 days late\n\n"
                                     "Nothing is sent until you approve each one."},
]

if __name__ == '__main__':
    base.main()
