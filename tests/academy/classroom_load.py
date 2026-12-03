#!/usr/bin/env python3
"""Bounded mixed-language classroom load test, disposable hosted VM only."""
import concurrent.futures
import json
import os
from pathlib import Path
import statistics
import threading
import time
import uuid

from recovery_smoke import check, payload, queue, request
from user_code_acceptance import acceptance_client, decode

SIZES = (16,)
CAPACITY = 16

def fixture(i):
    value = 1000 + i
    if i % 3 == 0:
        return (1401, f"print({value})\n", f"{value}\n")
    if i % 3 == 1:
        return (1501, f"class Main {{ public static void main(String[] args) {{ System.out.println({value}); }} }}", f"{value}\n")
    return (1701, f"#include <iostream>\nint main(){{ std::cout << {value} << std::endl; }}\n", f"{value}\n")

def percentile(values, p):
    values = sorted(values)
    return round(values[max(0, __import__('math').ceil(len(values) * p) - 1)], 3)

def run_wave(size):
    barrier = threading.Barrier(size, timeout=30)
    def student(index):
        client = acceptance_client(os.environ)
        case = fixture(index)
        barrier.wait()
        started = time.monotonic()
        deadline = started + 180
        retries = 0
        while True:
            status, data = client.request('POST', '/submissions?base64_encoded=true&wait=false', payload(case))
            if status == 201:
                break
            # Retry only an explicit capacity rejection, never an ambiguous
            # network failure or arbitrary 503. Each accepted job is unique.
            check(status == 503 and data.get('error') == 'queue is full', f'unexpected admission status {status}')
            retries += 1
            check(time.monotonic() < deadline, 'admission deadline exceeded')
            time.sleep(min(1.0, .15 + retries * .05) + (index % 7) * .03)
        token = data['token']
        check(str(uuid.UUID(token)) == token, 'invalid token')
        admitted = time.monotonic()
        while True:
            result = request(client, 'GET', f'/submissions/{token}?base64_encoded=true&fields=status,stdout,exit_code,time,memory,wall_time', 200)
            if result['status']['id'] not in (1, 2):
                break
            check(time.monotonic() < deadline, 'completion deadline exceeded')
            time.sleep(.25 + (index % 7) * .02)
        check(result['status']['id'] == 3 and result['exit_code'] == 0 and
              decode(result, 'stdout') == case[2], f'incorrect result for fixture {index}')
        check(all(result.get(k) is not None for k in ('time', 'memory', 'wall_time')), 'missing execution metrics')
        finished = time.monotonic()
        return dict(token=token, profile=case[0], retries=retries,
                    admission_s=admitted-started, admitted_to_result_s=finished-admitted,
                    end_to_end_s=finished-started, sandbox_cpu_s=float(result['time']),
                    sandbox_wall_s=float(result['wall_time']), sandbox_memory_kib=int(result['memory']))
    control = acceptance_client(os.environ)
    queue(control, 0, 0)
    started = time.monotonic()
    peak = 0
    samples = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=size) as pool:
        futures = [pool.submit(student, i) for i in range(size)]
        while not all(f.done() for f in futures):
            data = request(control, 'GET', '/workers', 200)[0]
            outstanding = data['size'] + data['working']
            check(0 <= outstanding <= CAPACITY and data['working'] <= 1, 'queue or worker bound exceeded')
            peak = max(peak, outstanding)
            samples += 1
            time.sleep(.15)
        rows = [f.result() for f in futures]
    elapsed = time.monotonic() - started
    queue(control, 0, 0)
    check(len({row['token'] for row in rows}) == size, 'duplicate accepted token')
    check(all(row['retries'] == 0 for row in rows), 'classroom-sized queue rejected initial submissions')
    stats = dict(students=size, completed=len(rows), rejected_capacity_attempts=sum(r['retries'] for r in rows),
                 elapsed_s=round(elapsed, 3), jobs_per_s=round(size/elapsed, 3),
                 peak_sampled_outstanding=peak, queue_samples=samples,
                 admission_p50_s=round(statistics.median(r['admission_s'] for r in rows), 3),
                 admission_p95_s=percentile([r['admission_s'] for r in rows], .95),
                 end_to_end_p50_s=round(statistics.median(r['end_to_end_s'] for r in rows), 3),
                 end_to_end_p95_s=percentile([r['end_to_end_s'] for r in rows], .95),
                 end_to_end_max_s=round(max(r['end_to_end_s'] for r in rows), 3),
                 max_sandbox_memory_kib=max(r['sandbox_memory_kib'] for r in rows))
    print('LOAD PASS: ' + json.dumps(stats, sort_keys=True), flush=True)
    for row in rows:
        del row['token']
    return dict(summary=stats, jobs=rows)

def main():
    check(os.environ.get('GITHUB_ACTIONS') == 'true' and
          os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted' and
          os.environ.get('POSTGRES_DB') == 'rinzler_acceptance' and
          os.environ.get('MAX_QUEUE_SIZE') == str(CAPACITY) and
          os.environ.get('JUDGE0_BOX_COUNT') == '1', 'expected disposable single-worker VM')
    result = dict(revision=os.environ.get('GITHUB_SHA'), queue_capacity=CAPACITY, workers=1, waves=[])
    for size in SIZES:
        result['waves'].append(run_wave(size))
    path = Path(os.environ['RUNNER_TEMP']) / 'rinzler-load-report.json'
    with path.open('x') as stream:
        json.dump(result, stream, indent=2)
    print('RINZLER CLASSROOM LOAD: 16/16 PASS', flush=True)

if __name__ == '__main__':
    main()
