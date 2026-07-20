# 예시: React(Vite) → nginx. 다른 정적 프론트면 build 산출물 경로(dist)만 맞춰 교체.
# 배치 위치: frontend/Dockerfile
FROM node:20-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN npm install
COPY . .
RUN npm run build

FROM nginx:alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 80