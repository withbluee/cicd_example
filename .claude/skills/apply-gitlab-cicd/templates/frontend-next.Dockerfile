# 예시: Next.js (SSR, standalone). next.config.js 에 output: 'standalone' 필요.
# 정적 export(SSG)만 쓰면 이게 아니라 frontend.Dockerfile(nginx)을 쓸 것.
# 배치 위치: frontend/Dockerfile
FROM node:20-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN npm install
COPY . .
RUN npm run build

FROM node:20-alpine
WORKDIR /app
ENV NODE_ENV=production
COPY --from=build /app/.next/standalone ./
COPY --from=build /app/.next/static ./.next/static
COPY --from=build /app/public ./public
EXPOSE 3000
CMD ["node", "server.js"]