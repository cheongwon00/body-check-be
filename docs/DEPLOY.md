# 배포 안내

서버 한 대(EC2)에 서비스 전체를 올린다. 사진만 S3에 따로 저장한다.

```
사용자 ─▶ https://body-check.duckdns.org
            │
            ▼
   ┌─ EC2 (Docker) ───────────────────────────────┐
   │  web (Caddy)  ─ /api/* ─▶ app (Spring) ─▶ mysql │
   │   └ 그 밖의 주소: 화면 파일                      │
   └───────────────────────────────────────────────┘
                                 │ 사진 올리기·지우기
                                 ▼
                                S3 ◀─ 사진 보기는 사용자가 S3에서 직접
```

## 먼저 알아 둘 개념

| 말 | 뜻 |
| --- | --- |
| 이미지 | 프로그램과 실행에 필요한 것(Java, Node 등)을 한 덩어리로 묶은 것. 설치 파일과 비슷하다. |
| 컨테이너 | 이미지를 실행한 것. 서로 격리된 작은 컴퓨터처럼 동작한다. 지우고 다시 만들어도 된다. |
| Dockerfile | 이미지를 만드는 순서를 적은 파일. |
| compose 파일 | 컨테이너 여러 개를 어떻게 함께 띄울지 적은 파일. 명령 한 줄로 전부 켜고 끈다. |
| 볼륨 | 컨테이너를 지워도 남는 저장 공간. DB 데이터와 HTTPS 인증서를 여기에 둔다. |
| 리버스 프록시 | 요청을 맨 앞에서 받아 뒤의 프로그램에 넘겨 주는 서버. 여기서는 Caddy가 한다. HTTPS 처리도 맡는다. |
| 환경 변수 | 코드 밖에서 넣어 주는 설정값. 비밀번호처럼 코드에 적으면 안 되는 값을 `.env` 파일로 넣는다. |

배포에 쓰는 파일:

| 파일 | 역할 |
| --- | --- |
| `Dockerfile` (백엔드 저장소) | Spring 서버 이미지를 만든다. |
| `Dockerfile` (프런트엔드 저장소) | 화면을 빌드해 Caddy에 담은 이미지를 만든다. |
| `deploy/compose.prod.yaml` | mysql, app, web 세 컨테이너를 띄운다. |
| `deploy/Caddyfile` | 어떤 요청을 어디로 보낼지, HTTPS를 어떤 도메인으로 받을지. |
| `deploy/.env.example` | 서버에서 채워야 하는 값의 목록. |

## 1. AWS에서 준비 (한 번만)

리전은 버킷과 같은 **시드니**.

1. **EC2 만들기**: Ubuntu, `t3.micro`(메모리 1GB), 디스크 20GB. 메모리가 모자라면 나중에 인스턴스를 중지하고 유형을 `t3.small`로 바꿀 수 있다. 키 페어를 새로 만들어 `.pem` 파일을 잘 보관한다.
2. **보안 그룹** (서버의 방화벽): 아래 세 가지만 연다.

   | 포트 | 누구에게 | 용도 |
   | --- | --- | --- |
   | 22 | 내 IP | 서버 접속(SSH) |
   | 80 | 모두 | HTTP (인증서 발급과 HTTPS로 넘기기) |
   | 443 | 모두 | HTTPS |

3. **탄력적 IP**: 고정 IP를 받아 EC2에 연결한다. 연결하지 않고 두면 요금이 나간다.
4. **IAM 역할**: `docs/S3.md` 4번의 정책을 가진 역할을 만들어 EC2에 붙인다 (EC2 → 작업 → 보안 → IAM 역할 수정).
   서버에는 액세스 키를 넣지 않는다.
5. **메타데이터 홉 제한을 2로**: EC2 → 작업 → 인스턴스 설정 → 인스턴스 메타데이터 옵션 수정 → "메타데이터 응답 홉 제한"을 2로.
   컨테이너 안의 프로그램이 4번의 역할을 읽어 오려면 필요하다. 1이면 사진을 올릴 때 `Unable to load credentials` 오류가 난다.
6. **DuckDNS**: `body-check`의 current ip에 탄력적 IP를 넣는다.

## 2. 서버 준비 (한 번만)

내 컴퓨터에서 서버에 접속한다.

```bash
chmod 400 키파일.pem
ssh -i 키파일.pem ubuntu@탄력적IP
```

서버에서 실행한다.

```bash
# Docker 설치 (Docker 공식 설치 스크립트)
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker ubuntu     # sudo 없이 docker 를 쓰게 한다
exit                               # 나갔다가 다시 접속해야 적용된다
```

다시 접속해서:

```bash
# 스왑 4GB: 메모리가 모자랄 때 디스크를 대신 쓴다. 메모리가 1GB 뿐이라 꼭 필요하다 (특히 이미지를 만들 때).
sudo fallocate -l 4G /swapfile && sudo chmod 600 /swapfile
sudo mkswap /swapfile && sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

# 두 저장소를 같은 폴더에 나란히 받는다
mkdir ~/app && cd ~/app
git clone https://github.com/cheongwon00/body-check-be.git
git clone https://github.com/cheongwon00/body-check-fe.git

# 운영용 값 채우기
cd ~/app/body-check-be/deploy
cp .env.example .env
nano .env        # 값을 채우고 Ctrl+O, Enter, Ctrl+X
```

## 3. 띄우기

```bash
cd ~/app/body-check-be/deploy
docker compose -f compose.prod.yaml up -d --build
```

처음에는 이미지를 만드느라 20~30분 걸릴 수 있다 (메모리가 작아 스왑을 쓰기 때문). 멈춘 것처럼 보여도 기다린다. 확인:

```bash
docker compose -f compose.prod.yaml ps              # 세 개가 모두 Up 인가
docker compose -f compose.prod.yaml logs -f app     # Spring 로그 (Ctrl+C 로 나가기)
docker compose -f compose.prod.yaml logs web        # 인증서 발급 과정
```

브라우저에서 `https://body-check.duckdns.org` 를 연다.

## 4. 코드를 고친 뒤 다시 배포

`docs/CD.md`의 설정을 마쳤다면 **`main`에 push하는 것만으로 자동 배포된다.**

손으로 배포해야 할 때 (GitHub Actions가 멈췄을 때 등):

```bash
cd ~/app/body-check-be && git pull
bash deploy/deploy.sh                  # GHCR 의 최신 이미지로 교체
```

GHCR도 쓸 수 없을 때는 서버에서 직접 만든다 (t3.micro 에서는 20~30분 걸린다).

```bash
cd ~/app/body-check-fe && git pull
cd ~/app/body-check-be/deploy
docker compose -f compose.prod.yaml up -d --build
```

바뀐 컨테이너만 새로 만들어진다. DB 데이터와 인증서는 볼륨에 있어서 그대로다.

## 자주 쓰는 명령

```bash
docker compose -f compose.prod.yaml stop                 # 멈추기 (데이터는 남는다)
docker compose -f compose.prod.yaml restart app          # Spring 만 다시 켜기
docker compose -f compose.prod.yaml exec mysql mysql -uroot -p body_check    # DB 에 접속
```

**`down -v` 는 쓰지 않는다.** `-v` 가 볼륨까지 지워서 DB 가 통째로 사라진다.

## 막혔을 때

| 증상 | 볼 곳 |
| --- | --- |
| 사이트가 안 열린다 | 보안 그룹의 80, 443 / DuckDNS의 IP / `logs web` |
| 인증서 오류 | `logs web`. DuckDNS IP가 틀리면 발급에 실패한다. 고친 뒤 `restart web` |
| 화면은 뜨는데 데이터가 없다 | `logs app`. DB 접속 오류면 `.env`의 `DB_PASSWORD` 확인 |
| 사진 업로드 실패 | `logs app`. `Unable to load credentials`면 1번의 4, 5 / `AccessDenied`면 역할의 정책 |
| 이미지 만들다가 멈춘다 | 메모리 부족. `free -h`로 스왑이 켜져 있는지 확인. 그래도 안 되면 인스턴스를 `t3.small`로 키운다 |
| 서비스가 가끔 죽었다 살아난다 | 메모리 부족. `docker stats`로 사용량을 보고, 계속되면 `t3.small`로 키운다 |

## 아직 하지 않은 것

- DB 백업 (지금은 서버 디스크가 망가지면 데이터를 잃는다)
- 요청 횟수 제한
- 모니터링(Prometheus, Grafana)은 운영 구성에 넣지 않았다. 메모리 여유를 본 뒤 추가한다.
- DB 테이블은 아직 서버가 켜질 때 자동으로 맞춘다(`ddl-auto: update`). 칼럼 삭제나 이름 변경은 자동으로 되지 않는다.
