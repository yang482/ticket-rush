# 새로 알게 된 것: Kubernetes

## probe 세 가지의 역할과 값을 정하는 기준

2026-12-23 · 관련: `docs/experiments/k8s/27-api-recovery.md`, `infra/k8s/api.yaml`

셋 다 노드의 kubelet이 정해진 간격으로 앱에 요청을 보내 확인한다. 묻는 것과 실패했을 때 하는 일이 다르다.

| probe | 묻는 것 | 실패하면 | 확인하는 때 |
|---|---|---|---|
| startup | 다 떴나? | 컨테이너를 다시 띄운다 | 뜰 때만. 성공할 때까지 나머지 둘은 쉰다 |
| readiness | 지금 요청을 받아도 되나? | Service에서 뺀다. 성공하면 다시 넣는다 | 계속 |
| liveness | 다시 띄워야 하나? | 컨테이너를 다시 띄운다 | 계속 |

probe 종류는 이 셋이 전부다. 대신 확인하는 방법이 네 가지라, probe마다 하나를 골라 쓴다.

| 방법 | 성공으로 보는 것 | 쓰기 좋은 곳 |
|---|---|---|
| `httpGet` | 응답 코드가 200~399 | 웹 앱. 이 프로젝트가 쓴다 |
| `tcpSocket` | 포트가 열려 있음 | HTTP가 없는 서버. 멈춘 앱도 포트는 열려 있을 수 있어 놓치기 쉽다 |
| `grpc` | gRPC 상태 확인 응답이 `SERVING` | gRPC 서버 |
| `exec` | 컨테이너 안에서 실행한 명령이 0으로 끝남 | 위 방법을 쓸 수 없는 앱. 매번 프로세스를 띄워 부담이 있다 |

값을 정할 때:

| probe | 값을 줄이면 | 값을 늘리면 | 이 프로젝트 |
|---|---|---|---|
| readiness | 멈춘 Pod로 가는 요청이 준다. 잠깐 느려도 빠진다 | 실패하는 요청이 는다 | 2초 간격, 3번 실패(기본값) |
| liveness | 빨리 다시 띄운다. 바쁜 앱까지 죽일 수 있다 | Pod가 줄어든 채로 오래 버틴다 | 5초 간격, 3번 실패 |
| startup | 느리게 뜨는 앱을 죽일 수 있다 | 뜨다가 멈춘 앱을 늦게 알아챈다 | 최대 60초 |

- **readiness는 민감하게, liveness는 둔하게 잡는다.** Service에서 빠지는 것은 금방 되돌아오지만, 다시 띄우면 처리하던 요청을 잃는다.
- **liveness에서 DB나 Redis 상태를 보지 않는다.** DB가 멈추면 멀쩡한 API까지 모두 다시 뜨고, 그래도 해결되지 않는다.

probe가 막지 못하는 것:

- **알아채기 전에 이미 보낸 요청.** 실험 27에서 약 2~7초 동안 실패했다. 같은 `requestId`로 재시도해 해결한다.
- **응답은 하지만 예매만 실패하는 경우.** 오류율 같은 지표를 따로 봐야 한다.
- **데이터가 어긋나는 것.** 재고 확보와 저장 사이에 죽는 경우는 앱이 다뤄야 한다.

프로세스가 죽는 것은 probe가 없어도 쿠버네티스가 알아채고 다시 띄운다.

공식 문서: [개념과 전체 설정값](https://kubernetes.io/docs/concepts/workloads/pods/probes/), [설정 예제](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/) ([한국어](https://kubernetes.io/ko/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/))

## 어느 클러스터에 들어가고, 안에서는 무엇으로 구분하나

2026-12-22 · 관련: `infra/k8s/kustomization.yaml`, `infra/k8s/api.yaml`, `infra/server/deploy.sh`

어느 클러스터로 갈지는 YAML이 아니라 `kubectl`로 보낼 때 정한다(`--context kind-ticket-rush`). 클러스터 안에서는 네임스페이스로 묶고, 라벨과 이름으로 연결한다.

| 구분 | 역할 | 이 프로젝트 |
|---|---|---|
| 컨텍스트 | 어느 클러스터로 보낼지 | `kind-ticket-rush` |
| 네임스페이스 | 클러스터 안의 폴더 같은 구분 | `ticket-rush` |
| 라벨 | Service가 자기 Pod를 찾는 표시 | `app: ticket-api` |
| 이름 | Pod가 설정을 찾는 방법 | `ticket-rush-config` |

헷갈렸던 것:

- **`infra/k8s/`는 클러스터를 만드는 파일이 아니다.** 클러스터는 `infra/kind/cluster.yaml`을 `kind`가 읽어 만든다. `infra/k8s/`는 이미 있는 클러스터 안에 앱을 띄운다.
- **네임스페이스는 YAML마다 적혀 있지 않다.** `kustomization.yaml` 한 곳에만 있고, `kubectl kustomize`가 파일들을 합치면서 각각에 넣어 준다.
- **파일 하나만 `kubectl apply -f`로 직접 보내면 이 과정을 거치지 않는다.** `-n ticket-rush`를 붙이지 않으면 기본 설정에서는 `default` 네임스페이스에 들어간다.

## 매니페스트(YAML)는 누가 읽고, 설정은 어떻게 앱까지 가나

2026-12-22 · 관련: `infra/k8s/config.env`, `infra/k8s/api.yaml`, `infra/server/deploy.sh`

`kubectl`이 파일을 읽어 클러스터에 보내고, Pod를 띄우고 유지하는 것은 클러스터가 한다. Docker로 전달하는 것이 아니다.

```
YAML ─ kubectl apply ─▶ 클러스터(API 서버)가 받아 저장 ─▶ 저장된 상태가 되도록 Pod를 띄우고 유지
```

- 배포가 끝나면 YAML 파일이나 `kubectl`이 없어도 앱은 계속 돈다. Pod가 죽으면 클러스터가 저장해 둔 내용을 보고 다시 띄운다.
- 이 프로젝트에서 Docker가 하는 일은 이미지 빌드와, kind의 노드 역할을 하는 컨테이너 실행이다.

설정값이 앱까지 가는 길:

1. `config.env`로 만든 ConfigMap은 값에 이름을 붙여 저장만 한다.
2. `api.yaml`의 `envFrom`이 그 이름을 찾아, Pod를 띄울 때 환경 변수로 넣는다. Compose의 `environment:`와 역할이 같다.
3. Spring이 `SPRING_DATA_REDIS_HOST`를 `spring.data.redis.host`로 읽는다. 환경 변수가 `application.yaml`보다 우선해 `localhost`를 덮어쓴다.

헷갈렸던 것:

- **YAML의 `kind:`와 도구 kind는 다르다.** `kind: ConfigMap`은 무엇을 만드는지 적는 "종류"이고, 도구 kind는 Kubernetes IN Docker의 줄임말이다.
- **ConfigMap만 고쳐 다시 보내도 떠 있는 Pod의 환경 변수는 바뀌지 않는다.** Pod를 다시 띄워야 새 값을 읽는다.
- **ConfigMap은 이름을 바꿔야 버전이 남는다.** 같은 이름으로 고치면 이전 값이 사라져, 앱을 되돌려도 새로 뜨는 Pod는 잘못된 값을 읽는다. kustomize `configMapGenerator`는 내용에 따라 이름을 바꿔 준다 ([실험 26](../experiments/k8s/26-config-rollback.md)).

## Kubernetes 기본 용어: 클러스터, 노드, Pod, Service

2026-12-22 · 관련: `docs/decisions/012-k8s-environment.md`

클러스터는 서버 묶음, 노드는 서버, Pod는 서버에서 도는 앱, Service는 Pod들 앞의 고정 주소 겸 분배기다.

| 용어 | 뜻 | 이 프로젝트 |
|---|---|---|
| 클러스터 | k8s가 관리하는 노드 묶음 | `ticket-rush` |
| 노드 | 클러스터에 속한 서버 한 대 | 3개 |
| 컨트롤 플레인 | Pod를 어디에 띄울지 정하고 상태를 관리하는 노드 | 1개 |
| 워커 | 앱 Pod가 실행되는 노드 | 2개 |
| Pod | 앱이 실행되는 가장 작은 단위. 보통 앱 컨테이너 하나가 들어간다 | API, 컨슈머 (예정) |
| Deployment | Pod를 몇 개 유지할지 선언한다. 죽으면 새로 만들고, 새 버전으로 차례로 바꾼다 | API 2개, 컨슈머 1개 (예정) |
| Service | Pod들 앞의 고정 주소. 준비된 Pod로 연결을 나눈다 | API 앞에 하나 (예정) |
| NodePort | Service를 노드의 포트로 여는 방식 | 30080 |
| 매니페스트 | 원하는 상태를 적은 YAML 파일 | `infra/` |
| kind | Docker 컨테이너 하나를 노드 한 대처럼 써서 클러스터를 만드는 도구 (Kubernetes IN Docker) | 서버 한 대에 노드 3개 |

헷갈렸던 것:

- **워커 노드와 Pod는 다르다.** 노드는 서버이고 Pod는 그 안에서 실행된다. 노드 하나에 Pod가 여러 개 들어간다. Pod가 죽으면 그 앱만 새로 뜨고, 노드가 죽으면 그 안의 Pod가 모두 멈춘다. 그래서 API 2개를 서로 다른 워커에 나눠 둔다.
- **Service는 게이트웨이가 아니라 클러스터 안의 로드밸런서에 가깝다.** Service는 IP와 포트만 보고 나눈다. 도메인이나 URL 경로로 나누는 것은 게이트웨이(Gateway, Ingress)이고, 보통 게이트웨이 → Service → Pod 순서로 놓는다.
- **Service는 요청이 아니라 연결 단위로 나눈다.** 클라이언트가 연결을 재사용하면 요청이 한 Pod로 몰릴 수 있다.
- **Pod는 새로 만들어지면 이름과 IP가 바뀐다.** 그래서 Pod에 직접 접속하지 않고 Service를 거친다.
