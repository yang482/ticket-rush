# 새로 알게 된 것: Kubernetes

## 서버 2대 이중화와 Kubernetes 비교, 순차 배포 자동화

2026-12-22 · 관련: `docs/experiments/k8s/21-k8s-deploy.md`

내가 해본 이중화는 로드밸런서 뒤에 서버 2대를 두고, Jenkins로 한 대씩 배포하면서 로그를 눈으로 확인하고 다음 서버로 넘어가는 방식이다. Kubernetes도 구조와 배포 순서는 거의 같고, 사람이 하던 확인과 복구를 클러스터가 한다.

| | 서버 2대 이중화 | Kubernetes |
|---|---|---|
| 요청을 나눠 주는 것 | L4, nginx | Service |
| 대상 목록 | 서버 IP를 직접 등록 | 라벨로 자동 등록 |
| 앱이 죽으면 | systemd나 사람이 다시 띄움 | 클러스터가 다시 띄움 |
| 서버가 죽으면 | 남은 한 대로 버팀 | 자원이 있으면 다른 노드에 Pod를 새로 띄움 |
| 배포 | 한 대씩 빼고, 교체하고, 확인한 뒤 넣음 | 같은 순서를 자동으로 함. 확인은 readiness probe가 함 |

21에서 배포 직후 요청이 실패한 것은 probe가 없어 "확인한 뒤"가 빠졌기 때문으로 보인다(추정).

**Kubernetes 없이 자동화한다면**

- **내 생각:** 셸 스크립트로 한 서버의 배포를 끝내고, 이어서 다음 서버의 배포를 호출한다.
- **보완할 점 (AI):** 한 대씩 차례로 바꾸는 방향은 롤링 배포와 같다. 여기에 두 가지가 필요하다.
  - 눈으로 보던 로그를 헬스 체크로 바꾼다. 로드밸런서에서 빼기 → 처리 중인 요청 기다리기 → 교체 → 헬스 체크 → 다시 넣기 순서로 하고, 실패하면 멈춰 나머지 서버를 이전 버전으로 남긴다.
  - 서버가 다음 서버를 부르기보다 한곳에서 차례로 지휘한다. 어디까지 배포됐는지 알기 쉽고, 서버끼리 접속 권한을 줄 필요가 없다.
- **다른 방법 (써 보지 않음):**
  - Jenkins Pipeline: 위 순서를 배포 단계로 작성한다.
  - Ansible: `serial: 1`로 한 대씩 배포한다.
  - 블루-그린: 새 버전을 옆에 모두 띄워 확인한 뒤 한 번에 전환한다. 되돌리기가 빠르지만 자원이 두 배 필요하다.
  - AWS CodeDeploy: 로드밸런서에서 빼고 넣기, 확인, 되돌리기를 제공한다.

Kubernetes를 써도 그대로인 것:

- 중복 방지와 재고 정합성은 앱이 책임진다.
- DB, Redis, Kafka의 이중화는 별개다. 지금은 하나씩이다.
- 지금의 워커 2개는 물리 서버 한 대 안의 컨테이너다. 그 서버가 꺼지면 모두 멈춘다.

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

2026-12-22 · 관련: `infra/k8s/config.yaml`, `infra/k8s/api.yaml`, `infra/server/deploy.sh`

`kubectl`이 파일을 읽어 클러스터에 보내고, Pod를 띄우고 유지하는 것은 클러스터가 한다. Docker로 전달하는 것이 아니다.

```
YAML ─ kubectl apply ─▶ 클러스터(API 서버)가 받아 저장 ─▶ 저장된 상태가 되도록 Pod를 띄우고 유지
```

- 배포가 끝나면 YAML 파일이나 `kubectl`이 없어도 앱은 계속 돈다. Pod가 죽으면 클러스터가 저장해 둔 내용을 보고 다시 띄운다.
- 이 프로젝트에서 Docker가 하는 일은 이미지 빌드와, kind의 노드 역할을 하는 컨테이너 실행이다.

설정값이 앱까지 가는 길:

1. `config.yaml`(ConfigMap)은 값에 이름을 붙여 저장만 한다.
2. `api.yaml`의 `envFrom`이 그 이름을 찾아, Pod를 띄울 때 환경 변수로 넣는다. Compose의 `environment:`와 역할이 같다.
3. Spring이 `SPRING_DATA_REDIS_HOST`를 `spring.data.redis.host`로 읽는다. 환경 변수가 `application.yaml`보다 우선해 `localhost`를 덮어쓴다.

헷갈렸던 것:

- **YAML의 `kind:`와 도구 kind는 다르다.** `kind: ConfigMap`은 무엇을 만드는지 적는 "종류"이고, 도구 kind는 Kubernetes IN Docker의 줄임말이다.
- **ConfigMap만 고쳐 다시 보내도 떠 있는 Pod의 환경 변수는 바뀌지 않는다.** Pod를 다시 띄워야 새 값을 읽는다.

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
