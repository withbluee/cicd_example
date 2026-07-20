import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// 로컬 개발(npm run dev) 시 /api 요청을 백엔드로 프록시.
// 운영(컨테이너)에서는 nginx.conf가 같은 역할을 한다.
export default defineConfig({
  plugins: [react()],
  server: {
    proxy: {
      '/api': 'http://localhost:8080'
    }
  }
})
