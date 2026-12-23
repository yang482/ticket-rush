"""run.sh의 결과를 요청 단위로 합쳐 센다. 사용법: summarize.py <결과 폴더>"""
import collections, csv, datetime, json, re, sys



def epoch(text):
    """소수점 자릿수가 제각각인 시각을 읽는다 (Python 3.9는 3자리나 6자리만 읽는다)"""
    text = re.sub(r"\.(\d+)", lambda m: "." + m[1][:6].ljust(6, "0"), text.replace("Z", "+00:00"))
    return datetime.datetime.fromisoformat(text).timestamp()


out = sys.argv[1]
reqs = {}
for line in open(f"{out}/k6.json"):
    p = json.loads(line)
    if p.get("metric") == "http_req_duration" and p["type"] == "Point":
        t = p["data"]["tags"]
        end = epoch(p["data"]["time"])
        ms = p["data"]["value"]
        if t.get("error_code") == "1050":
            ms = 10000  # 시간 초과. 접속도 못 했으면 k6가 0ms로 기록하므로, steady.js의 제한 시간으로 센다
        reqs[t["requestId"]] = dict(end=end, ms=ms, status=t["status"], error=t.get("error_code", ""), pod="")

events, saved, saved_at, stock, tomcat = [], [], {}, "", {}
for line in open(f"{out}/server.log"):
    w = line.split()
    if line.startswith("LOG "):
        if "Tomcat started" in line:
            tomcat[w[1]] = epoch(w[2])
        elif len(w) >= 5 and w[2] == "ACCESS" and w[3] in reqs:
            reqs[w[3]]["pod"] = w[1]
    elif line.startswith("SAVED "):
        saved.append(w[1])
        if len(w) > 2:
            saved_at[w[1]] = float(w[2])
    elif len(w) > 1 and w[1] == "STOCK":
        stock = " ".join(w[2:])
    elif w:
        events.append((float(w[0]), " ".join(w[1:])))
assert events[-1][1] == "END", "서버 쪽 기록이 끝나지 않았습니다"

t0 = next((t for t, e in events if e.startswith(("DEPLOY_START", "FAULT_START"))), min(r["end"] for r in reqs.values()))
with open(f"{out}/requests.csv", "w", newline="") as f:
    c = csv.writer(f); c.writerow(["requestId", "end", "sec_from_deploy", "ms", "status", "error_code", "pod"])
    for i, r in sorted(reqs.items(), key=lambda x: x[1]["end"]):
        c.writerow([i, f"{r['end']:.3f}", f"{r['end'] - t0:.2f}", f"{r['ms']:.1f}", r["status"], r["error"], r["pod"]])

ok = {i for i, r in reqs.items() if r["status"] == "202"}
fail = {i: r for i, r in reqs.items() if i not in ok}
print(f"요청 {len(reqs)}  202 {len(ok)}  실패 {len(fail)}  "
      f"(status/k6 오류: {dict(collections.Counter(r['status'] + '/' + r['error'] for r in fail.values()))})")
if fail:
    s = sorted(r["end"] - r["ms"] / 1000 - t0 for r in fail.values())
    print(f"실패한 요청을 보낸 때: 시작 뒤 {s[0]:.1f}초 ~ {s[-1]:.1f}초")
    back = next((t for t, e in events if e.startswith("ROLLBACK_START")), None)
    if back:
        late = [t for t in s if t > back - t0]
        print(f"되돌리기 시작 전 실패 {len(s) - len(late)}, 뒤 실패 {len(late)}"
              + (f", 마지막 실패는 되돌리기 시작 {late[-1] - (back - t0):.1f}초 뒤" if late else ""))
print(f"유실(202인데 저장 안 됨) {len(ok - set(saved))}  중복 저장 {len(saved) - len(set(saved))}  "
      f"실패로 보였지만 저장됨 {len(set(fail) & set(saved))}  {stock}")
print(f"응답한 Pod: {dict(collections.Counter(r['pod'] or '기록 없음' for i, r in reqs.items() if i in ok))}")
if any(e.startswith("FAULT_START consumer") for t, e in events):
    # 저장 시각은 트랜잭션이 시작된 시각이다(created_at)
    s = sorted(saved_at.values())
    gap, start = max((b - a, a) for a, b in zip(s, s[1:]))
    delay = {i: t - reqs[i]["end"] for i, t in saved_at.items() if i in ok}
    late = [saved_at[i] for i, d in delay.items() if d > 1]
    print(f"저장 공백 {gap:.1f}초 ({start - t0:.1f}초 ~ {start + gap - t0:.1f}초)  응답부터 저장까지 최대 {max(delay.values()):.1f}초  "
          f"1초 넘게 늦은 예매 {len(late)}건" + (f", 밀린 것을 다 저장한 때 {max(late) - t0:.1f}초" if late else ""))
for t, e in sorted(events):
    if e not in ("READY", "END"):
        print(f"  {t - t0:7.1f}초 {e}")
for p, t in sorted(tomcat.items(), key=lambda x: x[1]):
    if t > t0: print(f"  {t - t0:7.1f}초 포트 열림 {p}")
