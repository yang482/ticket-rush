# API와 컨슈머가 같은 이미지를 쓴다. 역할은 환경 변수로 나눈다 (decisions/010, 012)
FROM eclipse-temurin:25-jdk AS build
WORKDIR /src
COPY gradlew settings.gradle build.gradle ./
COPY gradle gradle
COPY src src
RUN --mount=type=cache,target=/root/.gradle ./gradlew --no-daemon bootJar

FROM eclipse-temurin:25-jre
WORKDIR /app
COPY --from=build /src/build/libs/*.jar app.jar
# root가 아닌 사용자로 실행한다
USER 10001
# 셸을 거치지 않고 실행해야 java가 종료 신호(SIGTERM)를 직접 받는다
ENTRYPOINT ["java", "-jar", "app.jar"]
