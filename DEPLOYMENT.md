# 배포 / CI·CD 구축 문서

> FDE 프로젝트의 GitLab CI/CD 구축 과정, 의사결정 근거, 구축 순서, 운영 주의사항을 정리한 문서.
> 대상: 같은 구조를 다시 구축하거나 인수인계받는 사람.

---

## 1. 개요

- **목적**: GitLab(self-hosted) 기반으로 main 브랜치 병합 시 단일 서버에 자동 배포(CD).
- **CI 범위**: 테스트를 거치는 CI(품질 게이트)는 **없음** — `bootJar`로 빌드(컴파일)만 검증하고 배포한다. 사내 개발용 자동 배포라 의도된 범위. 테스트 CI가 필요하면 → [§7](#7-스케일업-시-보강--변경-사항)(배포와 **분리된** MR 검증 스테이지).
- **구성**: `frontend(React+nginx)` + `backend(Spring Boot)` + `postgres` 를 docker-compose 한 단위로 배포.
- **핵심 방침**: 레지스트리를 쓰지 않고 **같은 서버의 로컬 docker 이미지**를 공유. 배포 디렉터리에는 `docker-compose.yml`만 남기고, 나머지(이미지)는 docker 데몬이 보관.

---

## 2. 환경

| 구분 | 내용 |
|---|---|
| 서버1 | Docker로 NAS/GitLab 운영 + 이전 서비스 소수. 성능 낮아 **신규 서비스 배포 X** |
| 서버2 | 팀별 계정·디렉터리 분리. **repo당 디렉터리 1개**, compose로 배포 관리. 공용 계정 별도 |
| GitLab | 파이프라인 기능 제공. **self-hosted라 runner는 직접 설치** 필요 |
| Runner | **shell executor** 사용 (단일 서버, 호스트에 직접 배포) |

---

## 3. 아키텍처 / 의사결정 기록 (왜 이렇게 했는가)

### 3.1 Runner executor — shell 선택
- **shell**: 호스트 OS에서 직접 실행. 오버헤드 적음. 단점은 CI 과정의 잔여 파일·환경변수 오염 위험.
- **docker(dind)**: 격리된 컨테이너에서 실행해 환경 오염 없음. 단, 그 안에서 띄운 컨테이너는 격리돼 **호스트에 직접 배포가 안 됨** + 단일 서버엔 오버엔지니어링.
- **결정**: 배포 대상이 "이 호스트"이고 `docker compose up`으로 호스트에 컨테이너를 띄워야 하므로 **shell**. 잔여물은 `docker image prune -f`로 정리.

### 3.2 레지스트리 — 미사용(로컬 이미지)
- 사내 GitLab의 **Container Registry가 관리자에 의해 비활성화**됨 → `$CI_REGISTRY` 빈값 → `docker login`이 Docker Hub로 가서 실패.
- runner와 배포 대상이 **같은 서버**이므로 레지스트리가 불필요:
  ```
  build: docker build -t fde-backend:latest .   → 호스트 로컬 docker에 저장
  deploy: docker compose up -d                  → 같은 호스트의 그 로컬 이미지 사용 (pull 없음)
  ```
- **결정**: `login/push/pull` 전부 제거. build의 `-t 이름`과 compose의 `image:` 이름을 **반드시 일치**시켜야 compose가 그 로컬 이미지를 찾음.

### 3.3 compose — build → image 전환
- 기존: compose `build:` (배포 디렉터리에 소스 전체가 있어야 함).
- 변경: compose `image: fde-*:latest`. 빌드는 CI가 하고, 배포 디렉터리엔 **compose + .env + certs만** 남김.
- 기존 build 방식은 `docker-compose.local.yml`로 백업(로컬 개발용).

### 3.4 트리거 — main push 자동 배포 (trunk-based CD)
- 개발은 **별도 개발 브랜치**에서, **main 병합 시 자동 배포**.
  ```yaml
  rules:
    - if: '$CI_COMMIT_BRANCH == "main"'
  ```
- **테스트 CI(품질 게이트)는 의도적으로 생략** — `bootJar`로 컴파일만 검증하고 단위/통합 테스트 스테이지는 없음. 사내 개발용 자동 배포라 every push마다 테스트를 도는 비용 대비 ROI가 낮아 뺐음. 따라서 검증은 **개발 브랜치/머지 전 수동**에 의존하고, **"main = 항상 배포 가능"이 유일한 안전망**(이 규율이 깨지면 컴파일만 통과한 코드가 곧장 운영 반영됨). 개발 브랜치에서 충분히 확인 후 머지.
- 품질 게이트가 필요해지면 → §7(배포와 **분리된** MR 검증 스테이지. 배포 파이프라인은 그대로 두고 MR 이벤트에 test stage만 추가).
- ⚠️ MR 이벤트(`merge_request_event`)로 배포하면 **리뷰 전 코드가 운영에 올라가므로 금지**. (MR은 검증용, 배포는 머지 후 main)

### 3.5 컨테이너 네임스페이스 — COMPOSE_PROJECT_NAME (.env)
- 한 서버에 여러 앱·계정의 컨테이너가 섞이므로 **prefix로 네임스페이스 분리**.
- `container_name`을 명시하면 prefix가 무시되므로 **container_name 제거** → compose 자동 명명에 맡김.
- prefix는 `export`(휘발성, 셸 세션 한정)가 아니라 **`.env`에 정적으로 박음**:
  ```bash
  # 파일 만들 때 whoami를 "한 번" 평가해 정적으로 고정 → 이후 CI·수동 모두 같은 값
  COMPOSE_PROJECT_NAME=공용계정명-fde-hhs
  ```
- 효과: 컨테이너명 `계정-fde-hhs-backend-1` 식. `docker compose ps`도 항상 일치(불일치는 export의 휘발성 때문이었음).

### 3.6 포트 구성
```
[브라우저] ─17100→443─▶ frontend(nginx, SSL 종단) ─/api─▶ backend:8070(컨테이너 내부)
                                                            └─▶ postgres:5432(컨테이너 내부)
[디비버]   ─17101→5432─▶ postgres (외부 개방, DB 점검용)
```
- **호스트 노출 포트**: `17100`(frontend), `17101`(postgres). **backend는 호스트 미노출**(컨테이너 내부 8070만).
- 규칙: **`ports:` 왼쪽(호스트 포트)만 서버 전체에서 유일하면 됨.** 컨테이너 내부 포트(443/8070/5432)는 compose마다 겹쳐도 무방.
- 컨테이너끼리는 **서비스 이름**(`backend`, `postgres`)으로 통신 → container_name과 무관.

### 3.7 SSL
- frontend nginx가 443을 종단, **self-signed 인증서**(도메인이 없어 Let's Encrypt 발급 불가).
- 브라우저 "주의 요함" 경고는 **암호화 문제가 아니라 신원 보증(공인 CA 서명) 부재** 때문. 기능은 정상.
- certs(`server.crt`, `server.key`)는 **git 제외**, 서버 배포 폴더에 직접 배치 → compose가 `./certs`로 마운트.

### 3.8 schema.sql
- backend의 `spring.sql.init.mode=always`가 시작 시 schema.sql을 실행(jar 내장).
- 배포 디렉터리엔 `src/`가 없으므로 **postgres의 schema.sql 마운트는 제거**(backend가 대신 생성).

### 3.9 시크릿
- `application-secret.properties`(JWT·Azure·Teams)는 **로컬 개발 전용**, 배포 이미지에 미포함.
- 결과: **배포 환경에서는 Azure 로그인·Teams 등 M365 연동 기능 비활성**(의도된 동작).
- 향후 배포에서 해당 기능이 필요해지면 → 마운트 또는 환경변수 주입 전략 도입(§7 참고).

---

## 4. 다른 사람이 구축할 때 — 단계별 순서

```
① Runner 설치 (shell executor)
   - 서버2에 gitlab-runner 설치
   - 공용 계정으로 재설치하여 실행 유저 변경 (팀 공용 배포 계정)

② Repo에 Runner 등록
   - GitLab repo > Settings > CI/CD > Runners 에서 runner 생성 → 토큰 발급
   - 서버에서 해당 토큰으로 runner register

③ Repo Runner 사용 설정
   - 해당 runner 활성화, 태그/경로 등 설정

④ GitLab CI/CD 변수 등록
   - $DEPLOY_PATH = 배포 디렉터리 절대경로 (예: /home/공용계정/deploy/fde-hhs)

⑤ 서버에 배포 디렉터리 + 준비물 사전 배치
   - mkdir -p "$DEPLOY_PATH/certs"
   - server.crt, server.key 를 $DEPLOY_PATH/certs/ 에 배치
   - (.env는 첫 배포 때 CI가 자동 생성 — 직접 값을 정하려면 미리 생성)

⑥ 소스에 compose / .gitlab-ci.yml 준비 (image 방식)
   - docker-compose.yml: image: fde-*:latest, ./certs 마운트, schema.sql 마운트 없음
   - .gitlab-ci.yml: build → cp compose → .env 생성 → compose up

⑦ 배포 실행
   - 개발 브랜치 작업 → main 병합 → 자동 배포 트리거
```

### 첫 배포 전 체크리스트
```
□ GitLab 변수 $DEPLOY_PATH 정의됨
□ $DEPLOY_PATH/certs/ 에 server.crt, server.key 배치
□ 호스트 포트 17100, 17101 이 다른 서비스와 안 겹침
□ runner가 공용 계정으로 동작 (whoami 결과 = 원하는 prefix)
□ main 브랜치 = 배포 가능 상태
```

---

## 5. 배포 흐름 (파이프라인 동작)

```
main 병합/푸시
   ↓ ($CI_COMMIT_BRANCH == "main")
GitLab runner (shell, 공용 계정)
   ├─ docker build -t fde-backend:latest .        (루트 Dockerfile)
   ├─ docker build -t fde-frontend:latest ./frontend
   ├─ cp docker-compose.yml → $DEPLOY_PATH
   ├─ .env 없으면 생성 (COMPOSE_PROJECT_NAME)
   ├─ cd $DEPLOY_PATH && docker compose up -d     (바뀐 컨테이너만 교체, 로컬 이미지 사용)
   └─ docker image prune -f                        (dangling 이미지 정리)
```
- `up -d`는 이미지가 바뀐 컨테이너만 재생성하므로 `down` 불필요(다운타임 최소).
- build 실패 시 `up`까지 안 가서 **이전 배포 유지**.

---

## 6. 운영 주의사항 / 트러블슈팅

| 증상 / 주의 | 원인 / 대응 |
|---|---|
| **`docker compose ps`가 빈 결과** | 프로젝트명 불일치. `.env`의 COMPOSE_PROJECT_NAME과 다른 셸 환경. → 배포 폴더에서 실행하거나 `docker compose -p <이름> ps` |
| **컨테이너명에 prefix 안 붙음** | `container_name`을 명시하면 COMPOSE_PROJECT_NAME 무시됨 → container_name 제거 |
| **`docker login` unauthorized (Docker Hub)** | `$CI_REGISTRY` 빈값 = Container Registry 비활성. 로컬 이미지 방식이면 login 불필요(제거) |
| **compose가 이미지를 못 찾음** | build `-t 이름` ≠ compose `image:` 이름. **반드시 일치** |
| **DB 데이터 소실** | `docker compose down -v` 절대 금지(`-v`가 볼륨 삭제). 평상시 `pull/up -d`만 |
| **호스트 포트 충돌** | `ports:` 왼쪽 숫자(17100/17101)만 유일하면 됨. 내부 포트는 무관 |
| **HTTPS 빨간 경고** | self-signed 정상 동작. 없애려면 사내 CA 신뢰 설치 또는 도메인+Let's Encrypt |
| **shell executor 잔여 파일** | `docker image prune -f`로 정리. 디스크 모니터링 |
| **배포 후 Azure 로그인 안 됨** | secret 미포함(의도). 기능 필요 시 §7 |

---

## 7. 스케일업 시 보강 / 변경 사항

규모가 커지거나 요건이 바뀌면 아래를 단계적으로 도입:

| 트리거가 되는 상황 | 보강 방향 |
|---|---|
| **배포 서버가 여러 대로 증가** | 로컬 이미지 → **레지스트리(push/pull)**. Container Registry 활성화 또는 Harbor 등. sha 태그로 **롤백**도 확보 |
| **롤백이 자주 필요** | 현재는 git revert 후 재배포가 유일. → 레지스트리 + **이미지 sha 태그**(`:커밋해시`) 보관 |
| **공인 도메인 확보 / 외부 공개** | self-signed → **Let's Encrypt(certbot) 자동 갱신**. 또는 사내 중앙 리버스 프록시에서 TLS 종단 |
| **코드 품질 게이트 필요** | MR 파이프라인에 **test/build 검증 스테이지** 추가(배포와 분리). main 자동배포 앞단에 안전망 |
| **DB 스키마 변경 잦음** | schema.sql(`IF NOT EXISTS`)의 한계 → **Flyway/Liquibase** 마이그레이션 도입 |
| **무중단 배포 필요** | 단일 인스턴스 재생성(수 초 끊김) → **blue-green / 롤링**(인스턴스 2개 + 프록시 전환) |
| **배포에서 M365 기능 필요** | secret을 **런타임 마운트** 또는 **CI/CD 변수→environment 주입**(git 제외 유지) |
| **러너 병렬·격리 필요** | shell → **docker executor(dind)** 또는 러너 증설 |
| **설정값 증가** | compose 변수화 + `.env`로 분리(이미지 태그, 포트, 프로젝트명 등 선언적 관리) |

---

## 8. 핵심 원칙 (요약)

1. **상태는 명령(export)이 아니라 파일(.env)로 선언** — 휘발성 불일치 방지.
2. **build `-t` 이름 == compose `image` 이름** — 로컬 이미지 공유의 생명줄.
3. **git에 없는 것(certs·secret)은 서버에 미리** — CI는 그것을 가정하고 건드리지 않음.
4. **호스트 포트만 유일하게** — 내부 포트는 격리되어 충돌 없음.
5. **main = 항상 배포 가능** — 검증은 머지 전, 배포는 머지 후.
6. **down -v 금지** — 운영 DB 보호.