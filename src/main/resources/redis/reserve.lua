-- 재고 확보 (decisions/007). Redis는 스크립트를 한 번에 실행하므로 아래 확인과 차감 사이에 다른 요청이 끼지 않는다.
-- KEYS[1] 재고 키, KEYS[2] 재고를 확보한 requestId 집합, ARGV[1] requestId
-- 반환: 1 확보, 0 매진, 2 이미 확보한 요청, -1 공연 없음
if redis.call('SISMEMBER', KEYS[2], ARGV[1]) == 1 then
  return 2
end
local stock = redis.call('GET', KEYS[1])
if not stock then
  return -1
end
if tonumber(stock) <= 0 then
  return 0
end
redis.call('DECR', KEYS[1])
redis.call('SADD', KEYS[2], ARGV[1])
return 1
