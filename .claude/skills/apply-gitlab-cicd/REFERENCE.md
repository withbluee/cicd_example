# REFERENCE — apply-gitlab-cicd

이 표준의 의사결정 근거, Runner 설치, 트러블슈팅, 스케일업.
(원본 실전 사례: `cicd_example/DEPLOYMENT.md`)

## 왜 이렇게 했나 (의사결정)

| 결정 | 이유 |
|------|------|
| **Runner-on-server (shell)** | 사내에 공용 Runner 없음 → 배포서버에 직접 설치. runner가 서버 안에 있으니 SSH 불필요. shell이라 호스트 docker 직접 사용(dind 불필요) |
| **레지스트리 생략** | 사내 Container Registry 비활성 + 빌드/실행이 같은 서버 → push/pull이 군더더기. 빌드 이미지를 compose가 바로 사용 |
| **`.env` 정적 prefix** | `export`는 그 CI 셸에서만 유효(휘발성) → 수동 `docker compose ps` 시 prefix 불일치로 컨테이너 안 보임. `.env`에 박으면 CI·수동 항상 일치 |
| **trunk-based (main push)** | 검증 스테이지 없는 단일 서버. "main = 항상 배포 가능" 규율이 안전망. MR 이벤트 배포는 리뷰 전 코드가 운영에 올라가므로 금지 |
| **`up -d` (down 없이)** | 바뀐 컨테이너만 교체 → 다운타임 최소. build 실패 시 up까지 안 가서 이전 배포 유지 |

## Runner 설치 (배포 계정으로, 서버에 한 번)

```bash
ssh <계정>@<서버IP> && docker ps        # sudo 없이 docker 떠야 정상

curl -L https://packages.gitlab.com/install/repositories/runner/gitlab-runner/script.deb.sh | sudo bash
sudo apt-get install gitlab-runner

# 배포 계정으로 실행되게 재설정 (컨테이너 prefix가 이 계정명이 됨)
sudo gitlab-runner stop && sudo gitlab-runner uninstall
sudo gitlab-runner install --user <계정> --working-directory /home/<계정>
sudo gitlab-runner start

# 등록 (그룹 Runner 권장: 그룹 하위 모든 repo가 공유 → repo마다 재설치 불필요)
sudo gitlab-runner register --non-interactive \
  --url https://<gitlab호스트> --token <토큰> --executor shell
```

**사내 사설 인증서면** 등록 전에 CA 신뢰 등록:
```bash
openssl s_client -showcerts -connect <gitlab호스트>:443 -servername <gitlab호스트> </dev/null 2>/dev/null \
  | openssl x509 -outform PEM | sudo tee /usr/local/share/ca-certificates/<gitlab호스트>.crt
sudo update-ca-certificates && sudo gitlab-runner restart
```

> Runner 공유 단위: **그룹 Runner 하나로 팀 전체 repo 공유**. `DEPLOY_PATH`만 repo별.

## 트러블슈팅

| 증상 | 원인 | 해결 |
|------|------|------|
| 빌드 영구 Pending | 쓸 수 있는 Runner 0개 | 위 "Runner 설치" |
| `x509: certificate signed by unknown authority` | 사내 GitLab 사설 인증서 | CA를 시스템 신뢰 등록 (위) |
| `prepare environment: exit status 1` | `~/.bash_logout`의 `clear_console`가 TTY 없는 환경서 실패 | `: > ~/.bash_logout` 로 비우기 |
| 배포 경로에 파일이 안 생김 | `DEPLOY_PATH`에 `~` 사용 → 따옴표 안 미확장 → runner 작업폴더 밑 `~` 폴더 생성 | 변수를 **절대경로**로 |
| 컨테이너 prefix 안 붙음 | compose에 `container_name:` 명시 → `COMPOSE_PROJECT_NAME` 무시됨 | `container_name` 제거 |
| prefix가 `gitlab-runner-...` | Runner가 기본 계정으로 돎 | `install --user <계정>` 재설정 |
| `docker login` unauthorized (Docker Hub) | `$CI_REGISTRY` 빈값 = 레지스트리 비활성 | 로컬 이미지 방식이면 login 불필요(제거) |
| compose가 이미지 못 찾음 | build `-t` 이름 ≠ compose `image:` | `${APP_NAME}` 한 곳에서 파생되게 |
| `up -d`로 `latest` 교체 안 됨(드묾) | 같은 태그 이미지 변경 미감지 | `docker compose up -d --force-recreate` |
| **DB 데이터 소실** | `docker compose down -v` 실행 | **`-v` 절대 금지** (볼륨 삭제). 평상시 `up -d`만 |

## SSL

- frontend nginx가 443 종단. 도메인 없으면 self-signed (브라우저 경고는 신원보증 부재일 뿐, 암호화는 정상).
- `certs/`(server.crt, server.key)는 **git 제외**, 서버 `$DEPLOY_PATH/certs/`에 직접 배치 → compose `./certs:/etc/nginx/certs:ro` 마운트.
- nginx.conf는 **컨테이너 내부 경로**(`/etc/nginx/certs/...`) 참조.
- 호스트 포트만 유일하면 됨. 컨테이너 내부 포트(443/8080 등)는 compose마다 겹쳐도 무방.

## 스케일업 (필요해지면 단계적으로)

| 상황 | 보강 |
|------|------|
| 배포 서버 여러 대 | 레지스트리(push/pull) + sha 태그로 롤백 확보 |
| 롤백 잦음 | 이미지 sha 태그(`:커밋해시`) 보관 |
| 외부 공개 | Let's Encrypt(certbot) 자동 갱신 |
| 품질 게이트 | MR 파이프라인에 test/build 검증(배포와 분리) |
| 무중단 배포 | blue-green / 롤링 (인스턴스 2개 + 프록시 전환) |
| 팀 격리 강화 | Runner에 `tags`로 팀별 격리, repo는 팀 그룹 하위로 |