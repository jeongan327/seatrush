// SeatRush 단계 부하(k6). 50 → 150 → 300 VU 로 올리며 각 단계를 1분씩 유지한다.
// 요청 비율: 조회 90%(목록·상세), 신청 10%. 설계 목표 300 RPS, 조회 p95 < 300ms, 오류율 < 1%.
//
// mon 에서:  k6 run --summary-export=/tmp/k6-cache.json /opt/seatrush/load/steps.js
// 내 PC 에서: k6 run -e BASE_URL=http://<service_ip> tests/load/steps.js
import http from 'k6/http';
import { check, sleep } from 'k6';

function loadTarget() {
  if (__ENV.BASE_URL) return __ENV.BASE_URL.replace(/\/$/, '');
  try {
    return open('./target.txt').trim().replace(/\/$/, '');
  } catch (e) {
    throw new Error('BASE_URL 이 없다. -e BASE_URL=http://<service_ip> 로 지정한다');
  }
}

const BASE = loadTarget();
const EVENTS = Number(__ENV.EVENT_COUNT || 5);
const RUN_ID = __ENV.RUN_ID || `${Date.now()}`;

// 신청의 409(매진·중복)는 정상 응답이다
http.setResponseCallback(http.expectedStatuses({ min: 200, max: 299 }, 409));

export const options = {
  scenarios: {
    steps: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: '30s', target: 50 },
        { duration: '1m', target: 50 },
        { duration: '30s', target: 150 },
        { duration: '1m', target: 150 },
        { duration: '30s', target: 300 },
        { duration: '1m', target: 300 },
        { duration: '30s', target: 0 },
      ],
      gracefulRampDown: '10s',
    },
  },
  thresholds: {
    'http_req_failed': ['rate<0.01'],
    'http_req_duration{type:read}': ['p(95)<300'],
    'http_req_duration{type:write}': ['p(95)<800'],
  },
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const r = Math.random();
  if (r < 0.9) {
    const url = r < 0.3 ? `${BASE}/api/events` : `${BASE}/api/events/${1 + Math.floor(Math.random() * EVENTS)}`;
    const res = http.get(url, { tags: { type: 'read' } });
    check(res, { 'read 200': (x) => x.status === 200 });
  } else {
    const eventId = 1 + Math.floor(Math.random() * EVENTS);
    const student = `LOAD-${RUN_ID}-${__VU}-${__ITER}`;
    const res = http.post(
      `${BASE}/api/events/${eventId}/reservations`,
      JSON.stringify({ student_id: student }),
      { headers: { 'Content-Type': 'application/json', 'Idempotency-Key': student }, tags: { type: 'write' } },
    );
    check(res, { 'write 201/409': (x) => x.status === 201 || x.status === 409 });
  }
  // 한 사용자가 1초에 한 번쯤 새로고침한다고 본다(300 VU ≈ 300 RPS)
  sleep(0.5 + Math.random());
}
