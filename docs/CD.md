# 자동 배포(CD) 설정

`main`에 push하면 두 저장소(body-check-be, body-check-fe)가 각각 이렇게 움직인다.

```
push → 검사(CI) → 이미지 만들어 GHCR에 올림 → AWS SSM으로 서버에 명령 → 서버가 새 이미지로 교체
```

- **이미지는 GitHub이 만든다.** 서버(t3.micro)에서 만들면 20~30분 걸리고 서버가 느려지기 때문이다. 서버는 받아서 교체만 한다(1분 안팎).
- **GHCR**(ghcr.io): GitHub의 이미지 저장소. `ghcr.io/cheongwon00/body-check-be`, `ghcr.io/cheongwon00/body-check-fe`
- **SSM**: AWS가 서버에 명령을 대신 전달해 주는 기능. 서버의 22번 포트를 열지 않아도 된다.
- **OIDC**: GitHub Actions가 AWS 키 없이 로그인하는 방법. GitHub이 "이 실행은 cheongwon00/body-check-be 저장소의 main에서 왔다"는 증명서를 주면, AWS가 그 증명서를 확인하고 미리 허락해 둔 역할을 잠깐 빌려준다. GitHub에 저장하는 비밀이 없다.

관련 파일: 두 저장소의 `.github/workflows/ci.yml`, 백엔드의 `deploy/deploy.sh`, `deploy/compose.prod.yaml`

## 한 번만 하는 설정

아래 값은 이 계정과 저장소에 맞춘 것이다.

| 값 | |
| --- | --- |
| AWS 계정 ID | `045245878348` |
| 리전 | `ap-southeast-2` (시드니) |
| GitHub 사용자 ID | `163231711` |
| body-check-be 저장소 ID | `1480296081` |
| body-check-fe 저장소 ID | `1482024332` |

### 1. 코드를 올리고 이미지 공개로 바꾸기

1. 두 저장소를 커밋하고 push한다. Actions 탭에서 "검사"와 "이미지 만들기"가 초록색이 되면 GHCR에 이미지가 생긴다. "서버에 배포"는 아직 설정 전이라 건너뛴다(회색).
2. GitHub 내 프로필 → **Packages** 탭 → `body-check-be` → 오른쪽 **Package settings** → 맨 아래 **Change visibility** → **Public**. `body-check-fe`도 같이 한다.
   처음 올린 이미지는 저장소가 공개여도 **비공개로 만들어진다.** 공개로 바꿔야 서버가 로그인 없이 받을 수 있다.

### 2. 서버가 SSM 명령을 받을 수 있게 하기

1. IAM → 역할 → `body-check-ec2` → **권한 추가** → **정책 연결** → `AmazonSSMManagedInstanceCore`를 검색해 체크 → 연결
2. 서버에 접속해서 SSM 에이전트를 다시 켠다 (권한이 바뀐 것을 바로 알게 한다).

   ```bash
   sudo snap restart amazon-ssm-agent
   ```

3. 콘솔 검색창에 **Systems Manager** → 왼쪽 **Fleet Manager**(또는 "관리형 노드")에 `body-check` 인스턴스가 **온라인**으로 보이면 된다. 몇 분 걸릴 수 있다.

### 3. GitHub을 AWS에 등록하기 (OIDC 공급자)

IAM → 왼쪽 **자격 증명 공급자** → **공급자 추가**

| 항목 | 값 |
| --- | --- |
| 공급자 유형 | OpenID Connect |
| 공급자 URL | `https://token.actions.githubusercontent.com` |
| 대상(Audience) | `sts.amazonaws.com` |

### 4. GitHub Actions가 빌릴 역할 만들기

1. IAM → 역할 → **역할 생성** → 신뢰할 수 있는 엔터티: **웹 자격 증명** → 자격 증명 공급자: `token.actions.githubusercontent.com`, Audience: `sts.amazonaws.com`
   GitHub 조직/저장소를 묻는 칸이 나오면 `cheongwon00`, `body-check-be`를 넣는다 (아래 3에서 통째로 바꾼다).
2. 권한 선택은 건너뛰고, 이름 `body-check-github-deploy`로 만든다.
3. 만든 역할 → **신뢰 관계** 탭 → **신뢰 정책 편집** → 내용을 전부 지우고 아래로 바꾼다.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::045245878348:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub": [
            "repo:cheongwon00@163231711/body-check-be@1480296081:ref:refs/heads/main",
            "repo:cheongwon00@163231711/body-check-fe@1482024332:ref:refs/heads/main"
          ]
        }
      }
    }
  ]
}
```

   이 두 저장소의 **main 브랜치**에서 실행된 것만 이 역할을 빌릴 수 있다는 뜻이다.
   2026년 7월 15일 이후에 만든 저장소는 증명서에 숫자 ID가 들어간다(`cheongwon00@163231711` 처럼). 콘솔이 자동으로 만들어 주는 정책은 옛 형식이라 그대로 두면 로그인에 실패한다.

4. 같은 역할 → **권한** 탭 → **권한 추가** → **인라인 정책 생성** → JSON에 아래를 넣고 이름 `body-check-deploy`로 저장한다. `인스턴스ID`는 EC2의 인스턴스 ID(`i-`로 시작)로 바꾼다.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "ssm:SendCommand",
      "Resource": [
        "arn:aws:ec2:ap-southeast-2:045245878348:instance/인스턴스ID",
        "arn:aws:ssm:ap-southeast-2::document/AWS-RunShellScript"
      ]
    },
    {
      "Effect": "Allow",
      "Action": "ssm:GetCommandInvocation",
      "Resource": "*"
    }
  ]
}
```

   이 서버 한 대에 셸 명령을 보내고 결과를 보는 것만 허락한다.

### 5. GitHub 저장소에 값 넣기

**두 저장소 모두** Settings → Secrets and variables → Actions → **Variables** 탭 → New repository variable

| 이름 | 값 |
| --- | --- |
| `AWS_DEPLOY_ROLE_ARN` | `arn:aws:iam::045245878348:role/body-check-github-deploy` |
| `EC2_INSTANCE_ID` | EC2의 인스턴스 ID (`i-…`) |

둘 다 비밀이 아니라서 Secrets가 아니라 Variables에 넣는다.

### 6. 시험

Actions 탭 → 가장 최근 실행 → 오른쪽 위 **Re-run all jobs**. 또는 아무 커밋이나 push한다.
"서버에 배포" 단계의 로그 끝에 서버 출력(`== 최신 이미지 받기` … `== 현재 상태`)이 나오고 초록색이면 성공이다.

## 막혔을 때

| 증상 | 원인 |
| --- | --- |
| "AWS 로그인" 단계에서 `Not authorized to perform sts:AssumeRoleWithWebIdentity` | 4-3의 신뢰 정책 (ID, 브랜치), 3의 공급자 |
| "배포 명령 보내기"에서 `AccessDenied` | 4-4의 인스턴스 ID |
| "배포 명령 보내기"에서 `InvalidInstanceId` | 2의 SSM 연결 (Fleet Manager에서 온라인인지) |
| 서버 출력에 `unauthorized` 또는 `denied` (이미지 받기) | 1-2의 패키지 공개 설정 |
| 서버 출력에 git 오류 | 서버의 저장소에 손으로 고친 파일이 있다. 서버에서 `git status`로 확인 |

## 되돌리기

문제가 있는 버전이 배포됐을 때, 서버에서 예전 커밋의 이미지로 바꿀 수 있다. 커밋 번호는 GitHub의 커밋 목록에서 확인한다.

```bash
cd ~/app/body-check-be/deploy
docker pull ghcr.io/cheongwon00/body-check-be:예전커밋번호
docker tag ghcr.io/cheongwon00/body-check-be:예전커밋번호 ghcr.io/cheongwon00/body-check-be:latest
docker compose -f compose.prod.yaml up -d --no-build app
```

그다음 코드를 고쳐서 다시 push하면 정상 배포로 돌아온다.
