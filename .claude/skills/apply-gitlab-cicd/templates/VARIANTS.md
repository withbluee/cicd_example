# 구성 변형 (compose 스니펫)

기본 템플릿은 `backend(Spring Boot) + frontend(React/Vite)`.
아래는 자주 쓰는 변형. **공통 규칙은 그대로** — image는 `${APP_NAME}-<서비스>`, `container_name` 금지, DB 볼륨은 named volume(`down -v` 금지), 비밀번호는 `.env`.

---

## 변형 1 — 단일 서비스 (백엔드 API만)

프론트가 없는 API 전용. **두 곳을 같이 고쳐야 함** — compose에서 frontend 제거 + CI에서 frontend build 줄 제거:

`.gitlab-ci.yml`의 build 부분 (빌드설정이 루트면 컨텍스트를 `.`로):

```yaml
    # 모노레포 단일 모듈:        docker build -t "${APP_NAME}-backend:latest" ./backend
    # 빌드설정이 루트에 있으면:  docker build -t "${APP_NAME}-backend:latest" .
    - docker build -t "${APP_NAME}-backend:latest" .
    # (frontend build 줄은 삭제)
```

compose는 backend만:

```yaml
services:
  backend:
    image: ${APP_NAME}-backend:latest
    restart: unless-stopped
    ports:
      - "18080:8080"        # API를 직접 노출 (nginx 없음)
```

---

## 변형 2 — 백킹 서비스 추가 (DB · 캐시 · 브로커)

compose에 서비스를 한 칸 더 얹는 것. **구조는 전부 동일** — `image` + `environment`(비밀번호는 `.env`) + (stateful이면) named volume + `depends_on`. 새 미들웨어는 아래 패턴을 복사하고 **바뀌는 축만 교체**한다.

golden example — PostgreSQL:

```yaml
services:
  backend:
    image: ${APP_NAME}-backend:latest
    restart: unless-stopped
    environment:
      - SPRING_DATASOURCE_URL=jdbc:postgresql://postgres:5432/appdb
      - SPRING_DATASOURCE_USERNAME=app
      - SPRING_DATASOURCE_PASSWORD=${DB_PASSWORD}   # .env에 정의
    expose: ["8080"]
    depends_on: [postgres]

  postgres:
    image: postgres:16
    restart: unless-stopped
    environment:
      - POSTGRES_DB=appdb
      - POSTGRES_USER=app
      - POSTGRES_PASSWORD=${DB_PASSWORD}
    volumes:
      - pgdata:/var/lib/postgresql/data       # stateful → named volume, down -v 금지
    # ports: ["17101:5432"]   # 외부 점검 필요할 때만

volumes:
  pgdata:
```

**바뀌는 축만** (위 패턴에서 `image`·env 키·볼륨 경로만 교체):

| 서비스 | image | 핵심 env | 데이터 볼륨 경로 | 비고 |
|--------|-------|----------|------------------|------|
| MariaDB | `mariadb:11` | `MARIADB_DATABASE/USER/PASSWORD` + `MARIADB_ROOT_PASSWORD` | `/var/lib/mysql` | root 비번 한 줄 더 |
| MongoDB | `mongo:7` | `MONGO_INITDB_ROOT_USERNAME/PASSWORD` | `/data/db` | Postgres와 동형(stateful) |
| Redis | `redis:7` | 기본 비번 없음(필요시 `--requirepass`) | `/data` (**영속 쓸 때만**) | 캐시 용도면 volume 생략 |
| Kafka | — | — | — | 단일 노드라도 KRaft/리스너 설정 필요 → 이 단순 패턴 **범위 밖**. REFERENCE 스케일업 참조 |

> 비밀번호(`DB_PASSWORD` 등)는 git/이미지에 넣지 말고 서버 `$DEPLOY_PATH/.env`에 추가하거나 GitLab 변수 → CI가 만드는 `.env`(COMPOSE_PROJECT_NAME, APP_NAME)에 한 줄 append.

---

## 변형 3 — 프론트가 Next.js

- 정적 export(SSG)면 React/Vite와 동일하게 nginx로 서빙 (`frontend.Dockerfile` 그대로).
- **SSR(서버 렌더링)**이면 node 서버로 띄움 → `frontend-next.Dockerfile` 사용 + `next.config.js`에 `output: 'standalone'`.
  - compose의 frontend는 `expose: ["3000"]`, nginx 프록시 대상은 `frontend:3000`.

---

## 변형 4 — 런타임 데이터 볼륨 (gitignore된 데이터에 의존하는 앱)

> ⚠️ **배포는 통과하는데 앱이 안 뜨는 대표 함정.** 앱이 동작에 큰 데이터 파일(지도·OSM·ML 모델·시드 DB 등)을 필요로 하는데 그게 `.gitignore`라면, **CI 체크아웃에도 이미지에도 없다.** 서버에 사람이 미리 갖다 둬야 한다.

DB의 named volume(컨테이너가 *생성*하는 데이터)과 다르다. 이건 **외부에서 받아오는 입력 데이터**라 자동 생성되지 않는다.

1. 서버에 데이터를 한 번 배치: `$DEPLOY_PATH/data/`에 직접 복사(scp 등)
2. compose에서 호스트 경로를 read-only 마운트:

```yaml
services:
  backend:
    image: ${APP_NAME}-backend:latest
    restart: unless-stopped
    volumes:
      - ./data:/app/data:ro     # 호스트 $DEPLOY_PATH/data → 컨테이너 내부 경로. ~ 금지
    expose: ["8080"]
```

3. 데이터가 없으면 컨테이너가 부팅에 실패하므로, **배포 전에 서버에 파일이 있는지 먼저 확인**(체크리스트 항목).