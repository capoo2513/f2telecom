[통합앱 개통 → AI비서 호시험 인계 2026-12-12]

■ 배경 / 목표
- 지금 호시험 작업의 출발점은 카톡 [F2] only 시험팀 방의 "NIA 측정했습니다" 보고.
- 통합앱 1.1.27(+27, 개통 빌드 #57)부터 팀원이 개통 작성 시 센싱 측정을 고름: 기본 ACTA측정 / NIA측정.
- NIA측정으로 밴드에 개통을 올리면 앱이 Firebase에 1건을 남김 → 호시험은 카톡·밴드 검색 대신 이 목록만 받아서 시작.
- 이번 대화에서 할 일: 호시험리스트에 "NIA받기" 매크로를 넣고, AI비서 점검 단계 1번을 이 매크로로 바꾸기.

■ 앱이 남기는 기록 (Firebase f2-telecom-online / Firestore)
- 컬렉션: NiaQueue (문서 id 자동)
- 언제: 밴드 앱이 열리는 순간 = 완료 처리 순간. 앱으로 안 돌아와도 기록됨.
  · 팀원이 돌아와서 [못 올림 (되돌리기)]를 누르면 그 문서는 삭제됨 (밴드에 못 올린 경우)
  · 인터넷이 없으면 휴대폰에 있다가 연결되면 올라감
- 필드
  · names    : 국소명 배열 (밴드 '국소명 :' 줄 그대로, 한 줄 = 한 칸. 예: ["(아)동탄역디에트르101동옥상AAUD_1","(아)동탄역디에트르101동옥상AAUD_2"])
  · station  : names 첫 줄
  · tpl      : 장비 이름 (예: 5G AAU, 4G RRU)
  · tech     : 5G / 4G
  · measure  : "NIA측정"
  · body     : 밴드 본문 전체 (첫 줄 "[개통] 5G AAU", 둘째 줄부터 "국소명 : ...", 그 다음 "측정 : NIA측정")
  · uid, user: 올린 팀원 (user = 표시 이름/이메일/전화번호 중 있는 것)
  · createdAt: 서버 시각 (timestamp)
  · status   : "대기"  ← 호시험이 받아 가면 "받음"으로 바꿀 것
- 밴드 본문에도 국소명 다음 줄에 "측정 : NIA측정" / "측정 : ACTA측정"이 들어감 (DU 글에는 없음)

■ 로그인 (엑셀 → Firebase)
- 호시험리스트에는 f2-telecom-online 로그인 모듈이 없음 (mod_SecurityAuth 는 라이선스용, 다른 Firebase).
- 시험팀 일정 엑셀의 mod_FirebaseAuth.bas 를 그대로 가져다 씀
  · 원본: C:\f2_telecom\기타\엑셀_로그인수정\mod_FirebaseAuth.bas
  · 계정: excel-sync@f2telecom.com (비밀번호·API 키는 모듈 안에 있음 → VBA 프로젝트 암호 걸기)
  · GetIdToken() / SetAuthHeader(http) 사용
  · PROJECT_ID(= f2-telecom-online), CleanText 는 시험팀 일정 엑셀의 Module2 에 있음 → 필요한 것만 같이 옮기기
- 참고 예시: mod_SiteSync.bas (같은 폴더) — Firestore REST 호출(documents:commit) 방식

■ Firestore 규칙 (아직 콘솔에 안 넣음)
- 지금 규칙으로도 로그인한 계정은 NiaQueue 읽기·쓰기 가능 → 매크로 개발·시험은 바로 가능.
- 좁힌 규칙 파일: C:\f2_telecom\기타\firestore_rules_NIA.txt
  · create: 로그인 + uid 가 본인 + status "대기"
  · delete: 올린 본인만
  · read, update: excel-sync@f2telecom.com 만 (팀원은 목록 못 봄)
- 매크로가 잘 되는 걸 확인한 뒤 콘솔(Firestore Database > 규칙)에 게시. 게시 전 지금 규칙 백업.

■ NIA받기 매크로 (호시험리스트에 추가할 것)
1. GetIdToken 으로 로그인
2. '대기'만 가져오기 — POST
   https://firestore.googleapis.com/v1/projects/f2-telecom-online/databases/(default)/documents:runQuery
   {"structuredQuery":{"from":[{"collectionId":"NiaQueue"}],
     "where":{"fieldFilter":{"field":{"fieldPath":"status"},"op":"EQUAL","value":{"stringValue":"대기"}}}}}
   (orderBy 를 같이 쓰면 색인이 필요할 수 있음 → 엑셀에서 createdAt 으로 정렬)
3. 문서마다 names 를 한 줄씩 국소로 처리 (_1, _2 는 각각 한 국소)
   - 기지국2026 C열(3행부터)에서 찾기: 띄어쓰기 무시, 앞 괄호 묶음((HK) 등)이 달라도 하나 맞으면 같은 국소 — 지금 AI비서 규칙 그대로
   - 있으면 건너뜀(이미 목록에 있음), 없으면 C열 끝에 추가
4. 추가한 행이 있으면 기존 [불러오기] 실행 → B(코드)·D·E·F 채움. 코드가 비면 지금 규칙대로 처리(되돌리기/확인필요)
5. 처리한 문서는 PATCH 로 status "받음" + receivedAt 기록
   PATCH .../documents/NiaQueue/<id>?updateMask.fieldPaths=status&updateMask.fieldPaths=receivedAt
6. 결과 요약(받은 건수, 추가한 국소, 이미 있던 국소, 확인필요)을 돌려주기 — 숨긴 엑셀 자동실행이면 창 없이 시트/반환값으로

■ AI비서 흐름 바꿀 곳
- 점검 단계 1번: 카톡 "NIA 측정했습니다" 검색 → NIA받기 실행으로 바꿈
- 그 뒤(호시험리스트 C열 → 구축완료 → 개통파일 4종 → 작성대상)와 실행 단계(밴드 "믿음, 신뢰"에서 사진 받기 등)는 그대로
- 앱 1.1.27 을 모든 팀원이 쓰기 전까지는 '측정' 줄 없는 개통 글도 있으니, 당분간 카톡 확인도 같이 하기

■ 주의
- 같은 국소를 다시 올리면 문서가 하나 더 생김 → 3번의 '이미 있으면 건너뜀'으로 걸러짐
- 팀원이 [못 올림]을 누르면 문서가 지워지므로, '대기' 목록은 그때그때 최신으로 읽을 것
- Firebase 는 무료(Spark) 요금제 — '대기'만 조건으로 읽어서 읽기 횟수를 줄일 것

■ 시험 방법
1. 앱에서 아무 개통을 NIA측정으로 골라 밴드에 올림(시험용 밴드나 올린 뒤 삭제)
2. Firebase 콘솔 > Firestore > NiaQueue 에 status "대기" 문서 확인
3. 호시험리스트에서 NIA받기 실행 → C열 추가·불러오기·status "받음" 확인
