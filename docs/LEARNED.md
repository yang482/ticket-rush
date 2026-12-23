# 새로 알게 된 것

작업하면서 처음 알게 된 것만 짧게 남긴다. 내용은 주제별로 `docs/learned/`에 두고, 여기에는 목차만 둔다.

| 날짜 | 알게 된 것 | 주제 |
|---|---|---|
| 2026-12-24 | Argo CD로 배포 실패 알림을 받는 방법 | [cicd](learned/cicd.md) |
| 2026-12-23 | Argo CD가 이전 설정을 언제 지우나: prune, `PruneLast`, `Prune=false` | [cicd](learned/cicd.md) |
| 2026-12-23 | Argo CD와 쿠버네티스의 역할, `kustomization.yaml`이라는 약속 | [cicd](learned/cicd.md) |
| 2026-12-23 | probe 세 가지의 역할과 값을 정하는 기준 | [kubernetes](learned/kubernetes.md) |
| 2026-12-23 | 무중단을 위해 앱이 해야 하는 일 | [zero-downtime](learned/zero-downtime.md) |
| 2026-12-23 | 두 버전이 섞이는 동안 데이터가 잘못되는 것을 피하는 방법 | [zero-downtime](learned/zero-downtime.md) |
| 2026-12-23 | 종료가 오래 걸리거나 프로세스가 멈추면 | [zero-downtime](learned/zero-downtime.md) |
| 2026-12-23 | Pod가 뜰 때와 내려갈 때 요청이 실패하는 이유 | [zero-downtime](learned/zero-downtime.md) |
| 2026-12-22 | 서버 2대 이중화와 Kubernetes 비교, 순차 배포 자동화 | [zero-downtime](learned/zero-downtime.md) |
| 2026-12-22 | 어느 클러스터에 들어가고, 안에서는 무엇으로 구분하나 | [kubernetes](learned/kubernetes.md) |
| 2026-12-22 | 매니페스트(YAML)는 누가 읽고, 설정은 어떻게 앱까지 가나 | [kubernetes](learned/kubernetes.md) |
| 2026-12-22 | Kubernetes 기본 용어: 클러스터, 노드, Pod, Service | [kubernetes](learned/kubernetes.md) |
| 2026-12-18 | `ON CONFLICT`가 없는 DB에서 중복 저장 막기 | [database](learned/database.md) |
| 2026-12-18 | 강제 종료 뒤 컨슈머가 45초 동안 멈추는 이유 | [kafka](learned/kafka.md) |
| 2026-12-18 | 컨슈머 저장 속도를 더 높이는 방법 (이론, 측정 안 함) | [database](learned/database.md) |
| 2026-12-18 | 비동기 DB 드라이버(R2DBC)는 DB 안의 잠금을 줄이지 않는다 | [database](learned/database.md) |
| 2026-12-18 | Kafka 라이브러리 층: `kafka-clients` → `spring-kafka` → Boot starter | [kafka](learned/kafka.md) |
| 2026-12-17 | Redis에서 여러 단계를 원자적으로 처리하기: Lua 스크립트 | [redis](learned/redis.md) |
| 2026-12-17 | `@ConditionalOnProperty`로 구현체 하나만 등록하기 | [spring](learned/spring.md) |

## 남기는 방법

- 주제 파일의 맨 위에 쓰고, 목차 맨 위에 한 줄을 추가한다.
- 두 주제에 걸치면 더 가까운 한 곳에만 쓴다.
- 한 파일이 200줄을 넘으면 다시 나눈다.
