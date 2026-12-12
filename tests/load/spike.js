// 오픈 시각 순간 몰림(k6): 300명이 같은 행사(기본 event 3, 정원 80)에 동시에 신청한다.
// 끝나면 scripts/check-oversell.sh 로 정원 초과가 0건인지 확인한다.
//
// mon 에서:  k6 run /opt/seatrush/load/spike.js
// 내 PC 에서: k6 run -e BASE_URL=http://<service_ip> tests/load/spike.js
import http from 'k6/http';
import { check } from 'k6';
import { Counter } from 'k6/metrics';

function loadTarget() {
  if (__ENV.BASE_URL) return __ENV.BASE_URL.replace(/\/$/, '');
  try {
    return open('./target.txt').trim().replace(/\/$/, '');
  } catch (e) {
    throw new Error('BASE_URL 이 없다. -e BASE_URL=http://<service_ip> 로 지정한다');
  }
}

const BASE = loadTarget();
const EVENT_ID = Number(__ENV.EVENT_ID || 3);
const RUN_ID = __ENV.RUN_ID || `${Date.now()}`;
const booked = new Counter('booked');
const soldOut = new Counter('sold_out');

http.setResponseCallback(http.expectedStatuses({ min: 200, max: 299 }, 409));

export const options = {
  scenarios: {
    rush: {
      executor: 'per-vu-iterations',
      vus: Number(__ENV.VUS || 300),
      iterations: 1,
      maxDuration: '1m',
    },
  },
  thresholds: { 'http_req_failed': ['rate<0.01'] },
};

export default function () {
  const student = `SPIKE-${RUN_ID}-${__VU}`;
  const res = http.post(
    `${BASE}/api/events/${EVENT_ID}/reservations`,
    JSON.stringify({ student_id: student }),
    { headers: { 'Content-Type': 'application/json', 'Idempotency-Key': student } },
  );
  if (res.status === 201) booked.add(1);
  if (res.status === 409) soldOut.add(1);
  check(res, { '201 or 409': (x) => x.status === 201 || x.status === 409 });
}
