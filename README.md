# CICD Example

GitLab 기반 **CD(자동 배포) 최소 템플릿**. **main 브랜치에 push/머지** → 배포서버 Runner가 이미지 빌드 → 같은 서버에서 compose로 교체 기동.

- **백엔드**: Spring Boot 4.1.0 (`GET /api/hello`)
- **프론트**: React(Vite) → nginx (`/api`는 backend로 프록시)

.> 📦 **이 repo는 두 가지로 쓴다**: ① 그대로 돌려보는 **배포 샘플**, ② 새 프로젝트에 같은 CD를 붙여주는 **스킬**(`apply-gitlab-cicd`). 스킬만 떼서 쓰려면 → [Skill로 자동 적용](#skill로-자동-적용-claude-code-에이전트)

> ⚠️ **이건 "CI/CD"가 아니라 CD다.** 테스트를 거치는 CI(품질 게이트)는 없고, 빌드(컴파일) 성공 여부만 검증한다 — 사내 개발용 자동 배포가 목적이라 의도된 범위다. 테스트 CI가 필요하면 → [`DEPLOYMENT.md` §7](./DEPLOYMENT.md)(배포와 **분리된** MR 검증 스테이지).

> 이 문서는 **"어떻게 적용하나"**(실행)만 다룬다.
> **왜 이렇게 했는지 / 막히면 어떻게 / 나중에 뭘 보강** 은 → [`DEPLOYMENT.md`](./DEPLOYMENT.md)

---

## 목차

- [방식 요약](#방식-요약)
- [A. 이미 구축된 경우 — 새 repo에 적용 (빠른 길)](#a-이미-구축된-경우--새-repo에-적용-빠른-길)
- [B. 처음부터 구축 — Runner 설치 (서버에 한 번)](#b-처음부터-구축--runner-설치-서버에-한-번)
- [구조 / 로컬 테스트](#구조--로컬-테스트)
- [등록할 변수](#등록할-변수)
- [SSL 적용 (옵션)](#ssl-적용-옵션)
- [Skill로 자동 적용 (Claude Code 에이전트)](#skill로-자동-적용-claude-code-에이전트)
- [더 보기](#더-보기)

---

## 방식 요약

| 항목 | 선택 |
|------|------|
| 트리거 | **main push** (trunk-based, 검증은 머지 전) |
| 배포 | **②Runner-on-server** (배포서버에 Runner 설치 → SSH 불필요) |
| 이미지 | **레지스트리 생략** (같은 서버 로컬 이미지 직접 사용) |
| executor | **shell** (서버 docker 직접 사용) |
| prefix | **`.env`에 `COMPOSE_PROJECT_NAME` 정적 고정** (휘발성 불일치 방지) |

→ GitLab에 등록할 변수는 **`DEPLOY_PATH` 하나뿐.**

```mermaid
flowchart TD
    Dev[개발자] -->|git push origin main| GL["GitLab<br/>파이프라인 트리거<br/>rule: branch == main"]
    GL -->|job 할당| Runner

    subgraph Server["배포 서버 (단일 호스트)"]
        Runner["GitLab Runner<br/>shell executor"]
        Runner -->|"1 docker build"| IMG["로컬 이미지<br/>APP_NAME-backend / -frontend<br/>(레지스트리 없음)"]
        IMG -->|"2 cp compose + .env 최초생성"| DP["DEPLOY_PATH"]
        DP -->|"3 docker compose up -d"| CT["컨테이너 교체 기동<br/>prefix: 계정-APP_NAME"]
        CT -->|"4 docker image prune -f"| Clean["dangling 정리"]
    end

    CT -.->|"http://서버IP:호스트포트"| User["사용자 / 팀"]
```

> 빌드·배포 전 과정이 **하나의 배포 서버 박스 안** → 그래서 SSH도 레지스트리도 없다. 1~4 번호는 `.gitlab-ci.yml`의 script 단계와 1:1 대응.

---

## A. 이미 구축된 경우 — 새 repo에 적용 (빠른 길)

**전제**: 서버에 Runner(그룹/프로젝트) 등록됨, 배포 계정이 sudo 없이 docker 가능.

1. 파일 가져오기: `.gitlab-ci.yml`, `docker-compose.yml`, 각 `Dockerfile`, 각 `.dockerignore`(빌드 컨텍스트에 `build/`·`node_modules/` 등이 빨려들지 않게)
2. **`.gitlab-ci.yml`의 `APP_NAME` 한 줄**만 프로젝트명으로 변경 (build·compose·prefix가 자동으로 따라감):
   ```yaml
   variables:
     APP_NAME: "<프로젝트명>"
   ```
3. 서버에 배포 디렉토리 (`~/project/` 하위):
   ```bash
   mkdir -p /home/<계정>/project/<프로젝트>
   ```
4. GitLab `Settings > CI/CD > Variables` → **`DEPLOY_PATH`** = **절대경로** (`~` 금지)
5. 포트관리시스템(http://192.168.0.12:8080)에서 사용 포트 확인 + 등록
6. `git push origin main` → 자동 배포

---

## B. 처음부터 구축 — Runner 설치 (서버에 한 번)

```bash
# 배포 계정(예: shared)으로 접속, docker 권한 확인
ssh shared@192.168.0.12 && docker ps

# 설치
curl -L https://packages.gitlab.com/install/repositories/runner/gitlab-runner/script.deb.sh | sudo bash
sudo apt-get install gitlab-runner

# 배포 계정으로 실행되도록 재설정 (컨테이너 prefix가 이 계정명이 됨)
sudo gitlab-runner stop && sudo gitlab-runner uninstall
sudo gitlab-runner install --user shared --working-directory /home/shared
sudo gitlab-runner start

# 등록 (토큰: 그룹 Runner 권장)
sudo gitlab-runner register --non-interactive \
  --url https://git.solomonm.co.kr --token <토큰> --executor shell
```

사내 사설 인증서면 등록 전 CA 신뢰 등록 필요 → [`DEPLOYMENT.md` 트러블슈팅](./DEPLOYMENT.md) 참고.

> **✅ 검증**: `Settings > CI/CD > Runners`에 초록 점(online).

---

## 구조 / 로컬 테스트

```
backend/   Spring Boot — Dockerfile(gradlew → JRE), .dockerignore
frontend/  React(Vite) — Dockerfile(node → nginx), nginx.conf, .dockerignore
docker-compose.yml        # 배포용 (로컬 빌드 이미지 사용, image 이름 일치)
docker-compose.local.yml  # 로컬 테스트용 (소스 직접 빌드)
.gitlab-ci.yml            # build + deploy 한 job
```

```bash
docker compose -f docker-compose.local.yml up --build
# http://localhost:18080 → "Hello from Spring Boot!"
```

---

## 등록할 변수

| 변수 | 값 | 비고 |
|------|-----|------|
| `DEPLOY_PATH` | `/home/<계정>/project/<프로젝트>` | **절대경로** (`~` 쓰면 엉뚱한 곳 생성) |

> `COMPOSE_PROJECT_NAME`은 변수가 아니라 **첫 배포 때 `.env`로 서버에 자동 생성**된다.
> `CI_REGISTRY_*`, `SSH_*`, `DEPLOY_HOST/USER`는 이 방식에선 불필요.

---

## SSL 적용 (옵션)

인증서는 **git/이미지에 넣지 말고 서버에 두고 볼륨 마운트**.

```bash
mkdir -p $DEPLOY_PATH/certs    # server.crt, server.key 직접 배치 (.gitignore에 certs/ 포함)
```
```yaml
# docker-compose.yml
frontend:
  ports: ["18443:443"]
  volumes: ["./certs:/etc/nginx/certs:ro"]   # ~ 금지
```
```nginx
# nginx.conf (컨테이너 내부 경로)
listen 443 ssl;
ssl_certificate     /etc/nginx/certs/server.crt;
ssl_certificate_key /etc/nginx/certs/server.key;
```

상세(self-signed 경고·갱신 등) → [`DEPLOYMENT.md` §3.7](./DEPLOYMENT.md)

---

## Skill로 자동 적용 (Claude Code 에이전트)

이 repo엔 새 프로젝트에 위 CICD를 적용해주는 skill `apply-gitlab-cicd`가 들어있다.

```
.claude/skills/apply-gitlab-cicd/
├── SKILL.md       # 적합성 확인(전제 안 맞으면 멈춤) + 적용 절차 + 체크리스트
├── REFERENCE.md   # 의사결정 근거 · Runner 설치 · 트러블슈팅 · 스케일업
└── templates/     # 번들 템플릿 (gitlab-ci, compose, Dockerfile들, nginx, dockerignore, VARIANTS.md)
```

**쓰는 법** — 새 프로젝트에서 Claude Code에게:
```
"이 프로젝트에 gitlab cicd 붙여줘"   (또는 "배포 파이프라인 만들어줘")
```
→ 에이전트가 먼저 **적합성**(이 표준이 맞는 구조인지)을 확인하고, templates를 복사하고, `APP_NAME`을 설정하고, 등록할 변수·Runner·포트 체크리스트를 안내한다. 구성 변형(단일 서비스 / 백킹 서비스 추가(DB·캐시·브로커) / Next.js / 런타임 데이터 볼륨)은 `templates/VARIANTS.md`를 참조한다 — 백킹 서비스는 golden example 1개 + 차이 표로 새 미들웨어도 같은 패턴으로 적용.

**다른 프로젝트에서도 쓰려면** 글로벌로 복사 (self-contained라 그대로 동작):
```bash
cp -r .claude/skills/apply-gitlab-cicd ~/.claude/skills/
```

## 더 보기

- **의사결정 근거** (왜 shell/레지스트리생략/.env 등) → [`DEPLOYMENT.md` §3](./DEPLOYMENT.md)
- **트러블슈팅** (펜딩·x509·prefix·down -v 등) → [`DEPLOYMENT.md` §6](./DEPLOYMENT.md)
- **스케일업** (레지스트리·롤백·무중단 등) → [`DEPLOYMENT.md` §7](./DEPLOYMENT.md)
- **GitLab 공식 CI/CD 문서** (파이프라인·`rules`·executor 등) → https://docs.gitlab.com/17.9/topics/build_your_application/
