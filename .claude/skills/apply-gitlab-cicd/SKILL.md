---
name: apply-gitlab-cicd
description: 사내 self-hosted GitLab + 단일 개발서버 환경에 표준 CICD 파이프라인(Runner-on-server, 레지스트리 생략, .env prefix, trunk-based)을 새 프로젝트에 적용한다. Use when 사용자가 "CICD 붙여줘 / 배포 설정 / gitlab 파이프라인 / .gitlab-ci.yml 만들어줘 / 도커 배포 자동화" 등 새 repo에 GitLab 배포 자동화를 요청할 때.
---

# apply-gitlab-cicd

사내 GitLab(self-hosted) + 단일 개발서버에 표준 CICD를 적용한다.
의사결정 근거·트러블슈팅·Runner 설치·스케일업은 → [REFERENCE.md](REFERENCE.md)

## 표준 방식 (이유 없이 바꾸지 말 것)

- **Runner-on-server**: 배포서버에 shell executor runner 설치 → SSH 불필요 (runner가 서버 안에 있음)
- **레지스트리 생략**: 같은 서버의 로컬 docker 이미지 사용. `build -t` 이름 == compose `image:` (둘 다 `${APP_NAME}`에서 파생 → 불일치 사고 방지)
- **prefix는 .env에 정적 고정**: `COMPOSE_PROJECT_NAME=$(whoami)-${APP_NAME}`. `export`는 휘발성이라 **금지** (수동 명령과 불일치남)
- **trunk-based**: main push 시 자동 배포. 검증은 머지 *전* 개발 브랜치에서
- **교체**: `docker compose up -d` (down 없이, 다운타임 최소) → `docker image prune -f`
- **GitLab 변수는 `DEPLOY_PATH` 하나뿐** (절대경로, `~` 절대 금지 — 따옴표 안에서 미확장됨)

## 적용 전 — 적합성 확인 (안 맞으면 멈춤)

이 표준은 **사내 개발용 CD(자동 배포)**다 — main push 시 빌드→배포만 하고, 테스트를 거치는 **CI(품질 게이트)는 없다**(빌드 실패만 잡힘). 외부 사용자 대상 서비스 배포가 아님. 품질 게이트가 필요하면 → REFERENCE 스케일업(배포와 **분리된** MR 검증). 아래 전제가 하나라도 깨지면 이 표준의 범위 밖 → **멈추고 사용자와 상의**(깨진 항목은 REFERENCE 스케일업으로 연결):

- 배포 대상이 **단일 서버** (멀티 서버면 레지스트리 필요)
- **한 compose**에 전부 올림 (서버에 흩어지면 범위 밖)
- 빌드 = 실행이 **같은 서버**
- **trunk-based** 허용 (main 자동배포, 승인 게이트 불필요)
- 무중단/롤백 **엄격 요구 없음**

판별은 "이 구조가 맞는가"까지만. "자동배포를 할지 말지"는 팀 결정이라 스킬이 정하지 않는다.

## 적용 절차

0. **기존 배포 자산이 있으면**(Dockerfile / compose / `deploy.sh` 등) → 표준 템플릿으로 **대체**한다. 기존 수동 스크립트는 지우지 말고 같은 커밋에 남겨 diff로 비교 후, 다음 커밋에서 제거 판단. 기존 파일에만 있던 빌드 인자·환경변수는 템플릿으로 옮길 것.
1. `templates/`를 프로젝트 루트로 복사:
   - `gitlab-ci.yml` → `.gitlab-ci.yml`
   - `docker-compose.yml` → `docker-compose.yml`
   - `dockerignore` → 각 빌드 컨텍스트 루트의 `.dockerignore` (멀티스테이지면 `build/`·`data/`가 컨텍스트로 빨려드는 것 방지)
   - 앱 스택에 맞는 Dockerfile (예시: `backend.Dockerfile`→`backend/Dockerfile`, `frontend.Dockerfile`→`frontend/Dockerfile`, `nginx.conf`→`frontend/nginx.conf`)
2. **`.gitlab-ci.yml`의 `APP_NAME` 한 줄**을 프로젝트명으로 변경 (build·compose·prefix가 자동으로 따라감). **빌드 컨텍스트 확인**: 모노레포면 `./backend`, 빌드설정이 루트에 있는 단일 모듈이면 `.`로 (ci.yml 주석 참조).
3. 서비스 구성이 다르면(단일 서비스 / DB 추가 등) compose의 `services:` 조정.
   image 이름은 반드시 `${APP_NAME}-<서비스>` 패턴 유지
4. 포트: compose `ports:` **왼쪽(호스트 포트)**을 포트관리시스템에서 확인된 값으로. 내부 포트는 겹쳐도 무방
5. **기본 스택**: 백엔드 Spring Boot, 프론트 React(Vite). Next.js(SSR)는 `templates/frontend-next.Dockerfile`. 다른 스택이면 "멀티스테이지 빌드 → 경량 실행 이미지" 패턴 유지하고 교체
6. **구성 변형**(단일 서비스 / 백킹 서비스 추가(DB·캐시) / Next / **런타임 데이터 볼륨**) → `templates/VARIANTS.md` 참조. DB 비밀번호는 git/이미지 X, 서버 `.env` 또는 GitLab 변수. **앱이 gitignore된 큰 데이터 파일(지도·모델·시드 등)에 의존하면 변형4 필수** — CI 체크아웃에 없어 서버에 수동 사전 배치해야 함
7. 사용자에게 아래 체크리스트 안내

## 사용자에게 안내할 체크리스트

**서버** (배포 계정으로 접속):
- [ ] Runner 등록돼 있나? 없으면 설치 → REFERENCE.md "Runner 설치"
- [ ] 배포 디렉토리 생성: `mkdir -p /home/<계정>/project/<프로젝트>`

**GitLab**:
- [ ] `Settings > CI/CD > Variables`에 `DEPLOY_PATH` = 절대경로 (`~` 금지)

**배포 & 검증**:
- [ ] (변형4 해당 시) 런타임 데이터 파일을 `$DEPLOY_PATH/data/`에 사전 배치했나? (없으면 배포는 통과해도 컨테이너 부팅 실패)
- [ ] `git push origin main` → `CI/CD > Pipelines` 통과 확인
- [ ] `docker ps` → 컨테이너 prefix가 `<계정>-<APP_NAME>-...` 인지
- [ ] 브라우저로 `http://<서버IP>:<호스트포트>` 접속 확인

## SSL이 필요하면

인증서는 git/이미지에 **넣지 말고** 서버 `$DEPLOY_PATH/certs/`에 두고 compose 볼륨 마운트:
`volumes: ["./certs:/etc/nginx/certs:ro"]` (호스트 경로에 `~` 금지). nginx.conf는 컨테이너 내부 경로 참조. 상세 → REFERENCE.md.

## 막히면

증상별 원인·해결은 [REFERENCE.md](REFERENCE.md)의 트러블슈팅 표 참조 (펜딩 / x509 / prepare environment / `~` 경로 / prefix 안 붙음).