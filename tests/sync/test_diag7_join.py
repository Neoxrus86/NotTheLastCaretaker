"""Negative cases for the offline ST7 parser, all evidence is synthetic."""
import sys
import unittest
from io import BytesIO
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
try:
    from tools import analyze_diagnostics as cli
    from tools.diag7 import records, report
finally:
    sys.path.pop(0)

OLD = ['session version 701','session claim 0']
START = [*OLD,'save selected 0']
IMPORT = ['save import_begin 1','save import_end 1 15 1 1 1 1','save armed 1','save restore 1']
OFFER = ['save h_check 1 1 1 53 1 3600','save h_send 1 77 1 653','save h_reply 1 77 1 1 1 1444']
REPLY = ['save c_wait 77 653 1903 1 2777','save c_store 77 1 615 2777 1903','save c_reply 77 1']
OK = 'восстановлен и перечитан'
PAIR = 'ручные 1, авто 0'


def session(role, events, duplicate=None, gap=None, clock=False):
    def line(i, body):
        header = '[10:20:30.000] ' if clock else ''
        return f'{header}[Coop] diag7 v=1 role={role} run=12345678 link=1 n={i} t={(i-1)*10} {body}\n'
    body = line(1, 'open start')
    idx = 1
    for item in events:
        idx += 1 + int(item == gap)
        body += line(idx,'event '+item)
        if item == duplicate:
            body += line(idx, 'event save restore 9')
    body += line(idx+1,f'window stop span=100 events={len(events)} skipped=0 invalid=0 failed=0')
    payload = body.encode()
    return records.scan(BytesIO(payload),len(payload),limits=cli.reader)


def summary(role, events, **kw):
    return report.render([session(role, events, **kw)])[0]


def joined(host, guest):
    return report.render([session('H', [*OLD,*host]),session('C', [*OLD,*guest])])[0]


def broken(steps, role='C'):
    payload = b''
    for n, (body,link) in enumerate(steps,1):
        payload += f'[Coop] diag7 v=1 role={role} run=12345678 link={link} n={n} t={(n-1)*10} {body}\n'.encode()
    return records.scan(BytesIO(payload),len(payload),limits=cli.reader)


def steps(items):
    return [('open start',1)]+[('event '+e,1) for e in items]


def close(count,why='stop',skipped=0,link=1):
    return f'window {why} span=100 events={count} skipped={skipped} invalid=0 failed=0',link


class Audit(unittest.TestCase):
    def test_old_log_without_slot(self):
        self.assertIn(OK, summary('C',OLD+IMPORT))
        self.assertIn(PAIR, joined(OFFER,REPLY))

    def test_new_happy_path(self):
        self.assertIn(OK, summary('C',START+IMPORT))
        self.assertIn(PAIR, joined(['save h_slot 1 8']+OFFER,REPLY))

    def test_duplicate_sequence_conflicting_results(self):
        self.assertNotIn(OK, summary('C',START+IMPORT,duplicate=IMPORT[-1]))

    def test_gap_in_load(self):
        self.assertNotIn(OK, summary('C',START+IMPORT,gap=IMPORT[2]))

    def test_failed_import_receipt_was_not_attempted(self):
        seq = [IMPORT[0], 'save import_end 1 15 1 0 1 1', *IMPORT[2:]]
        self.assertNotIn(OK, summary('C',START+seq))

    def test_ended_before_restore(self):
        self.assertNotIn(OK, summary('C',START+IMPORT[:-1]+['session ended',IMPORT[-1]]))

    def test_slot_conflicting_with_h_check(self):
        self.assertNotIn(PAIR, joined(['save h_slot 1 10']+OFFER,REPLY))

    def test_slot_ordinal_reversed(self):
        self.assertNotIn('последнее замеченное',summary('H',START+['save h_slot 2 8','save h_slot 1 9']))

    def test_slot_supersedes_pending_offer(self):
        self.assertNotIn(PAIR, joined(['save h_slot 1 8',*OFFER[:2],'save h_slot 2 9',OFFER[-1]],REPLY))

    def test_wrong_age_single_send(self):
        self.assertNotIn(PAIR, joined(OFFER,['save c_wait 77 665 1915 1 2777','save c_store 77 1 615 2777 1915',REPLY[-1]]))

    def test_invalid_minute_marker(self):
        journal = session('H', START+['save slot_missing 2'], clock=True)
        text, _ = report.render([journal],report.selector('--minute','H@10:20'))
        self.assertNotIn('нет слота',text)
        self.assertIn('без расшифровки',text)

    def test_late_limit_does_not_hide_restore(self):
        rows = steps(START+IMPORT)+[('limit night skipped=10 metrics=0',1),close(7,skipped=10)]
        self.assertIn(OK,report.render([broken(rows)])[0])

    def test_early_limit_and_middle_unrelated_limits(self):
        for section,allowed in [('night',True),('save',False),('session',False)]:
            rows = steps(START+IMPORT[:2])+[(f'limit {section} skipped=1 metrics=0',1),close(5,'period',1)]
            rows += [('event '+e,1) for e in IMPORT[2:]]+[close(2)]
            self.assertEqual(allowed,OK in report.render([broken(rows)])[0])

    def test_first_three_limits_do_not_hide_later_duplicate(self):
        rows = steps(START+IMPORT)
        extra = [('limit night skipped=1 metrics=0',1),close(0,'period',1)]
        rows = rows[:1]+extra*3+rows[1:]
        payload=b''
        for n,(body,link) in enumerate(rows,1):
            prefix = f'[Coop] diag7 v=1 role=C run=12345678 link={link} n={n} t={(n-1)*10} '
            payload += (prefix+body+'\n').encode()
        payload += (prefix+'event save restore 9\n').encode()
        journal = records.scan(BytesIO(payload),len(payload),limits=cli.reader)
        self.assertNotIn(OK, report.render([journal])[0])

    def test_reconnect_before_import(self):
        for split,allowed in [(0,True),(1,False),(2,False),(3,False)]:
            rows = steps(START+IMPORT[:split])+[close(3+split,'link'),('open resume',2)]
            rows += [('event '+e,2) for e in IMPORT[split:]]+[close(4-split,link=2)]
            self.assertEqual(allowed,OK in report.render([broken(rows)])[0])

    def test_late_gap_does_not_hide_restore(self):
        self.assertIn(OK,summary('C',START+IMPORT+['save c_auto 1 0'],gap='save c_auto 1 0'))

    def test_absent_version_old_pair(self):
        text=report.render([session('H',OFFER),session('C',REPLY)])[0]
        self.assertIn(PAIR,text)
        self.assertNotIn('выбор записи',text)

    def test_second_or_third_transmission_valid(self):
        for count,age in ((2,2153),(3,3653)):
            host=[*OFFER[:2],'save h_send 1 77 2 2153',f'save h_reply 1 77 1 1 {count} 4800']
            guest=[f'save c_wait 77 {age} {age+1250} 1 6789',f'save c_store 77 1 615 6789 {age+1250}',REPLY[2]]
            self.assertIn(PAIR,joined(host,guest))

    def test_pause_during_profile_offer(self):
        host = [*OFFER[:2],'session transition 3 4',OFFER[-1]]
        self.assertNotIn(PAIR,joined(host,REPLY))

    def test_explicit_terminal_before_restore(self):
        self.assertNotIn(OK,summary('C',START+IMPORT[:-1]+['session transition 2 5',IMPORT[-1]]))

    def test_duplicate_slot_event_conflicts_with_receipt(self):
        self.assertNotIn(PAIR,joined(['save h_slot 1 8']*2+OFFER,REPLY))

    def test_slot_after_check(self):
        rows = [OFFER[0],'save h_slot 1 8',*OFFER[1:]]
        self.assertNotIn(PAIR,joined(rows,REPLY))
        self.assertNotIn('последнее замеченное',summary('H',OLD+rows))

    def test_partial_chain_explained(self):
        value=summary('C',START+IMPORT,gap=IMPORT[2])
        self.assertIn('есть отметка восстановления рюкзака',value)
        self.assertIn('цепочка не подтверждена',value)
        self.assertIn('завершил проверенный импорт',value)

    def test_import_receipt_failure_does_not_imply_bad_restore(self):
        for state in (2,3):
            seq = [IMPORT[0],f'save import_end 1 15 1 {state} 1 1',*IMPORT[2:]]
            result=summary('C',START+seq)
            self.assertIn(OK,result)
            self.assertIn('Квитанция файла не подтверждена',result)


if __name__ == "__main__":
    unittest.main()
