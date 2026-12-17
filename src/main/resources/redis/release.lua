-- DB 저장이 실패했을 때 확보한 재고를 돌려준다 (decisions/007).
-- 집합에서 지운 경우에만 재고를 늘려, 같은 요청을 두 번 돌려줘도 재고가 한 번만 늘어난다.
-- KEYS[1] 재고 키, KEYS[2] 재고를 확보한 requestId 집합, ARGV[1] requestId
if redis.call('SREM', KEYS[2], ARGV[1]) == 1 then
  redis.call('INCR', KEYS[1])
end
return 0
