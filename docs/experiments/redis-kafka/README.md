# 측정 절차

같은 조건에서 전후를 비교하기 위한 절차다. 이유는 `docs/decisions/004-measurement-procedure.md`.

## 준비 (한 번)

```bash
brew install k6               # macOS 기준. 다른 OS는 https://grafana.com/docs/k6/latest/set-up/install-k6/ (1.0 이상)
cp .env.example .env          # 처음 한 번
java -version                 # 25인지 확인
```

`java -jar`는 PATH의 `java`를 쓴다. 빌드는 Gradle이 JDK 25로 하므로, 실행하는 `java`가 25보다 낮으면 `UnsupportedClassVersionError`로 서버가 뜨지 않는다. 스크립트를 `bash`로 실행할 때는 셸 설정(`.zshrc` 등)을 읽지 않아 다른 Java가 잡힐 수 있다.

## 방식 하나 측정하기

**1. DB를 깨끗하게 띄운다.** 스키마가 바뀌었으면 `-v`로 볼륨까지 지운다.

```bash
docker compose down -v
docker compose up -d --wait
```

**2. 측정할 커밋에서 jar를 만들고 서버를 띄운다.** 커밋하지 않은 변경이 있으면 결과의 커밋 해시에 `-dirty`가 붙는다.

```bash
./gradlew bootJar
RESERVATION_STRATEGY=no-lock java -jar build/libs/ticket-rush-0.0.1-SNAPSHOT.jar
```

**3. 다른 터미널에서 3회 연속 실행한다.** 서버는 재시작하지 않는다. 매 회차 `run.sh`가 워밍업과 재고 초기화를 한다.

```bash
for i in 1 2 3; do PEAK_RPS=8000 MAX_VUS=8000 bash load-test/run.sh NN-no-lock; done
```

- 실험 이름은 `번호-방식`으로 시작한다. 서버 방식과 다르면 실행이 멈춘다.
- 한 회차는 약 85초다 (워밍업 30초 + 휴식 10초 + 측정 40초 + 초기화).
- 측정 중에는 IDE 인덱싱, 빌드, 브라우저 영상 등 무거운 작업을 하지 않는다.

**4. 결과를 실험 문서에 옮긴다.** `docs/experiments/redis-kafka/_template.md`를 `NN-이름.md`로 복사해서 채운다.

| 결과 파일 (`load-test/results/redis-kafka/실험이름/실행시각/`) | 옮길 곳 |
|---|---|
| `meta.txt` | 환경: 방식, 커밋 해시, PEAK_RPS, 워밍업 |
| `summary.json` | 처리량(`http_reqs.rate`), p95·p99(`http_req_duration`), 에러율(`http_req_failed`), `dropped_iterations` |
| `verify.txt` | 초과 판매(`oversold`), 재고 불일치(`stock_mismatch`) |
| `k6time.txt` | k6 CPU 사용: (user + sys) / real = 사용한 코어 수 |

3회의 중앙값을 README 결과 표에 적는다.

## 비교 기준 조건

방식 간 비교는 아래 조건으로 한다. 03에서 락 없는 방식의 한계(초당 약 4,500건)를 넘는 부하로 정했다.

| 값 | 기준 |
|---|---|
| `PEAK_RPS` | 8000 |
| `MAX_VUS` | 8000 |
| `STOCK` | 1000 |
| 그 밖의 값 | 아래 표의 기본값 |

01·02는 PEAK_RPS 500으로 측정했으므로 이후 실험과 직접 비교하지 않는다. 04는 워밍업을 보강하기 전(100 rps, 휴식 없음) 결과다.

락 없는 방식의 기준점은 05의 중앙값(처리량 4,433 req/s, p95 1,830ms)이다.

정합성은 모든 방식이 통과해야 한다: 3회 모두 초과 판매 0, 재고 불일치 0 (decisions/005). 락 없는 방식만 예외로, 정합성을 포기한 성능 상한선으로 쓴다.

성능은 처리량과 p95로 비교한다. 포화 상태에서는 회차마다 약 10% 흔들리므로(06), 중앙값 차이가 10% 안이면 잡음으로 본다. 초과 판매는 포화 상태에서 회차마다 2배 넘게 흔들리므로(04), 수치보다 발생 여부와 대략의 규모로 비교한다.

## 조건을 바꿀 때

한 실험에서는 하나만 바꾼다. 아래 값을 바꿨다면 실험 문서의 "바꾼 것"에 적는다.

| 값 | 위치 | 기본값 |
|---|---|---|
| 최대 부하 | `PEAK_RPS` | 500 |
| 워밍업 | `WARMUP_RPS`, `WARMUP_DURATION`, `WARMUP_REST`(초) | 2000, 30s, 10 |
| 커넥션 풀 | `application.yaml`의 `maximum-pool-size` | 10 |
| 재고 | `STOCK` | 1000 |
| k6 가상 사용자 상한 | `MAX_VUS` | 2000 |
