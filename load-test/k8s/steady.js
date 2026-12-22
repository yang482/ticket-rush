// 배포나 장애 중에도 요청이 일정하게 들어오게 하는 부하. 성능 측정용이 아니다 (decisions/012)
import http from 'k6/http';
import exec from 'k6/execution';

export const options = {
  // 예매자마다 새로 접속한다. 연결을 재사용하면 Service가 요청을 나누지 못하고 한 Pod로 몰린다
  noConnectionReuse: true,
  scenarios: {
    steady: {
      executor: 'constant-arrival-rate',
      rate: Number(__ENV.RPS || 50),
      timeUnit: '1s',
      duration: __ENV.DURATION || '60s',
      preAllocatedVUs: 100,
      maxVUs: 600,
    },
  },
};

export default function () {
  const requestId = crypto.randomUUID();
  http.post(
    `${__ENV.BASE_URL}/api/reservations`,
    JSON.stringify({ requestId, eventId: 1, userId: exec.scenario.iterationInTest + 1 }),
    {
      // X-Request-Id는 어느 Pod가 응답했는지 접근 로그에서 찾는 데 쓴다
      headers: { 'Content-Type': 'application/json', 'X-Request-Id': requestId },
      tags: { requestId },
      timeout: '10s',
    },
  );
}
