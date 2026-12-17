import http from 'k6/http';
import exec from 'k6/execution';
import { Counter } from 'k6/metrics';

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8080';
const PEAK_RPS = Number(__ENV.PEAK_RPS || 500);
// 가상 사용자 상한. 부하를 높였을 때 서버보다 k6가 먼저 막히지 않게 올린다
const MAX_VUS = Number(__ENV.MAX_VUS || 2000);
// WARMUP=1이면 측정 대신 고정 부하로 JVM을 데운다 (docs/decisions/004)
const WARMUP = __ENV.WARMUP === '1';
const WARMUP_RPS = Number(__ENV.WARMUP_RPS || 2000);
const WARMUP_DURATION = __ENV.WARMUP_DURATION || '30s';

const reserved = new Counter('reserved');
const soldOut = new Counter('sold_out');
const unexpected = new Counter('unexpected');

// 접수(202, kafka 방식)와 매진(409)도 정상 응답이므로 http_req_failed에서 제외한다
http.setResponseCallback(http.expectedStatuses(201, 202, 409));

export const options = {
  summaryTrendStats: ['avg', 'med', 'p(95)', 'p(99)', 'max'],
  scenarios: WARMUP ? {
    warmup: {
      // 재고 1000을 넘는 요청을 보내 성공과 매진 경로를 모두 데운다
      executor: 'constant-arrival-rate',
      rate: WARMUP_RPS,
      timeUnit: '1s',
      duration: WARMUP_DURATION,
      preAllocatedVUs: 50,
      maxVUs: 500,
    },
  } : {
    ticket_open: {
      // 서버가 느려져도 요청을 계속 보내는 open model
      executor: 'ramping-arrival-rate',
      startRate: 10,
      timeUnit: '1s',
      preAllocatedVUs: Math.min(200, MAX_VUS),
      maxVUs: MAX_VUS,
      stages: [
        { target: PEAK_RPS, duration: '5s' }, // 오픈 순간 폭주
        { target: PEAK_RPS, duration: '30s' },
        { target: 0, duration: '5s' },
      ],
    },
  },
};

export default function () {
  const res = http.post(
    `${BASE_URL}/api/reservations`,
    JSON.stringify({
      requestId: crypto.randomUUID(), // 요청마다 새 ID라 측정 중에는 중복 요청이 없다
      eventId: 1,
      userId: exec.scenario.iterationInTest + 1,
    }),
    { headers: { 'Content-Type': 'application/json' }, timeout: '10s' },
  );

  // kafka 방식은 저장 전에 응답하므로 202다 (decisions/008)
  if (res.status === 201 || res.status === 202) reserved.add(1);
  else if (res.status === 409) soldOut.add(1);
  else unexpected.add(1);
}
