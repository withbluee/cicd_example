import { useEffect, useState } from 'react'

export default function App() {
  const [data, setData] = useState(null)
  const [error, setError] = useState(null)

  useEffect(() => {
    fetch('/api/hello')
      .then((res) => res.json())
      .then(setData)
      .catch((e) => setError(String(e)))
  }, [])

  return (
    <div style={{ fontFamily: 'sans-serif', padding: 40 }}>
      <h1>CICD Example</h1>
      {error && <p style={{ color: 'red' }}>에러: {error}</p>}
      {data ? (
        <div>
          <p>백엔드 응답: <strong>{data.message}</strong></p>
          <p>버전: <code>{data.version}</code></p>
        </div>
      ) : (
        !error && <p>백엔드 응답 기다리는 중...</p>
      )}
    </div>
  )
}
