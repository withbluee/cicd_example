# 예시: Spring Boot (gradle wrapper). 다른 스택이면 "멀티스테이지 빌드 → 경량 실행 이미지" 패턴만 유지하고 교체.
# 배치 위치: backend/Dockerfile
FROM eclipse-temurin:17-jdk AS build
WORKDIR /app
COPY gradlew .
COPY gradle gradle
COPY build.gradle settings.gradle ./
COPY src src
RUN chmod +x gradlew && ./gradlew bootJar --no-daemon

FROM eclipse-temurin:17-jre
WORKDIR /app
COPY --from=build /app/build/libs/*.jar app.jar
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]