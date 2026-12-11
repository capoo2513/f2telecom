Attribute VB_Name = "mod_SiteSync"
Option Explicit

' ==========================================================================
' [공정경로 시트] 공정파일의 국소명 목록 -> Firebase(SiteNames) -> 앱 개통 국소명 자동완성
'                                                                    2026-11-06
'  공정경로 시트 : 3행 제목, 4행부터 (제목 줄은 C열이 '폴더 경로' 라서 자동으로 건너뜀)
'     B 이름 / C 폴더 경로 / D 파일 이름에 들어가는 글자 / E 시트명 / F 국소명 열(여러 개면 I,AI)
'     G 시작 행
'     H 내용있는열 제외 : 이 열(여러 개면 AG,AH)에 글자나 날짜가 있는 행의 국소명은 안 가져옴 (개통 끝난 국소)
'     I 열 / J 문구      : I 열에 J 문구가 들어 있는 행의 국소명은 안 가져옴 (예: AN / 구축완료, 문구 여러 개면 구축완료,철거)
'     K 마지막 업로드(자동) / L 건수(자동) / M 상태(자동)
'  공정파일     : C 폴더에서 이름에 D 글자가 들어간 엑셀 파일 중 가장 최신 것
'                 (파일 이름 앞 6자리 날짜 yymmdd 가 가장 큰 것, 날짜가 없으면 수정한 날짜)
'  Firebase     : SiteNames/<이름_시트명_열>  { names[], group, sheet, cols, file, count, updatedAt }
'                 SiteNames/_index           { docs[], updatedAt }   (앱은 여기 적힌 것만 씀)
'
'  자동 (파일 열고 5초 뒤) : 하루에 한 번만, 지난번과 목록이 달라진 줄만 올림 (조용히, 창 없음)
'  수동                    : Alt+F8 -> 국소명_업로드  (지금 바로 전부 다시 올림, 결과 창 표시)
'
'  ※ PROJECT_ID, CleanText 는 Module2, SetAuthHeader 는 mod_FirebaseAuth 것을 그대로 사용
'  ※ 하루 한 번 / 달라졌는지 기억은 이 PC 레지스트리(SaveSetting)에 → 엑셀을 저장 안 해도 유지
' ==========================================================================

Private Const CFG_SHEET As String = "공정경로"
Private Const FIRST_ROW As Long = 3
Private Const APP_KEY As String = "F2Telecom"
Private Const SEC_KEY As String = "SiteSync"

' ------------------------------------------------------------
' [수동] Alt+F8 -> 국소명_업로드 : 모든 줄을 지금 바로 올림
' ------------------------------------------------------------
Public Sub 국소명_업로드()
    Dim msg As String
    msg = RunSiteSync(True)
    MsgBox msg, vbInformation, "국소명 업로드"
End Sub

' ------------------------------------------------------------
' [자동] 파일을 열고 5초 뒤 (현재_통합_문서 Workbook_Open 에서 OnTime 으로 부름)
'   오늘 이미 확인했으면 바로 끝 / 목록이 달라진 줄만 올림 / 창 없이 조용히
' ------------------------------------------------------------
Public Sub 국소명_자동업로드()
    On Error Resume Next
    If GetSetting(APP_KEY, SEC_KEY, "lastDay", "") = Format(Date, "yyyy-mm-dd") Then Exit Sub
    RunSiteSync False
    Application.StatusBar = False
End Sub

' 반환: 결과 요약 글
Private Function RunSiteSync(force As Boolean) As String
    Dim ws As Worksheet, r As Long, lastRow As Long
    Dim openBooks As Object, docIds As String, report As String, k As Variant
    Dim nUp As Long, nSame As Long, nErr As Long
    Dim oldScr As Boolean, oldEvt As Boolean, oldAlert As Boolean, oldSec As Long

    On Error Resume Next
    Set ws = ThisWorkbook.Sheets(CFG_SHEET)
    On Error GoTo 0
    If ws Is Nothing Then
        RunSiteSync = "'" & CFG_SHEET & "' 시트가 없습니다."
        Exit Function
    End If

    oldScr = Application.ScreenUpdating
    oldEvt = Application.EnableEvents
    oldAlert = Application.DisplayAlerts
    oldSec = Application.AutomationSecurity
    Application.ScreenUpdating = False
    Application.EnableEvents = False      ' 공정파일의 매크로/이벤트가 돌지 않게
    Application.DisplayAlerts = False

    Set openBooks = CreateObject("Scripting.Dictionary")   ' 같은 파일은 한 번만 열기
    On Error GoTo Fail
    lastRow = ws.Cells(ws.Rows.Count, "C").End(xlUp).Row

    For r = FIRST_ROW To lastRow
        Dim grp As String, folder As String, key As String, sh As String, cols As String, startRow As Long
        grp = Trim(CStr(ws.Cells(r, "B").Value))
        folder = Trim(CStr(ws.Cells(r, "C").Value))
        key = Trim(CStr(ws.Cells(r, "D").Value))
        sh = Trim(CStr(ws.Cells(r, "E").Value))
        cols = UCase(Replace(Trim(CStr(ws.Cells(r, "F").Value)), " ", ""))
        startRow = Val(ws.Cells(r, "G").Value)
        If startRow < 1 Then startRow = 1
        Dim exCols As String, txtCols As String, txtWords As String, nSkip As Long
        exCols = UCase(Replace(Trim(CStr(ws.Cells(r, "H").Value)), " ", ""))
        txtCols = UCase(Replace(Trim(CStr(ws.Cells(r, "I").Value)), " ", ""))
        txtWords = Trim(CStr(ws.Cells(r, "J").Value))
        nSkip = 0

        If folder <> "" And sh <> "" And cols <> "" And folder <> "폴더 경로" Then
            Application.StatusBar = "국소명 업로드: " & grp & " " & sh & " 확인 중..."
            Dim status As String, fileName As String, names As Object, docId As String
            status = ""
            Set names = Nothing
            fileName = LatestFile(folder, key)
            If fileName = "" Then
                status = "파일 없음 (" & key & ")"
            Else
                Set names = ReadNames(openBooks, AddSlash(folder) & fileName, sh, cols, startRow, exCols, txtCols, txtWords, nSkip, status)
            End If

            docId = SafeId(grp & "_" & sh & "_" & Replace(cols, ",", "-"))
            If Not names Is Nothing Then
                If docIds <> "" Then docIds = docIds & ","
                docIds = docIds & "{""stringValue"":""" & CleanText(docId) & """}"

                Dim sig As String
                sig = ListSig(names)
                If force Or GetSetting(APP_KEY, SEC_KEY, "sig_" & docId, "") <> sig Then
                    If UploadNames(docId, grp, sh, cols, fileName, names) Then
                        SaveSetting APP_KEY, SEC_KEY, "sig_" & docId, sig
                        ws.Cells(r, "K").Value = Format(Now, "yyyy-mm-dd hh:nn")
                        status = "업로드 (" & fileName & ")"
                        nUp = nUp + 1
                    Else
                        status = "업로드 실패 (인터넷/로그인 확인)"
                        nErr = nErr + 1
                    End If
                Else
                    status = "변경 없음 (" & fileName & ")"
                    nSame = nSame + 1
                End If
                ws.Cells(r, "L").Value = names.Count
                If nSkip > 0 Then status = status & " · 끝난 국소 " & nSkip & "행 제외"
            Else
                nErr = nErr + 1
            End If
            ws.Cells(r, "M").Value = Format(Now, "mm/dd hh:nn") & " " & status
            If names Is Nothing Then
                report = report & "- " & grp & " / " & sh & " : " & status & vbCrLf
            Else
                report = report & "- " & grp & " / " & sh & " : " & status & " · " & names.Count & "개" & vbCrLf
            End If
        End If
    Next r

    ' 열어 둔 공정파일 닫기 (원래 열려 있던 것은 그대로)
    For Each k In openBooks.Keys
        If openBooks(k)(1) Then openBooks(k)(0).Close SaveChanges:=False
    Next k

    ' 앱이 쓸 목록 (_index) : 지금 시트에 있는 줄만
    If docIds <> "" And (nUp > 0 Or force Or GetSetting(APP_KEY, SEC_KEY, "index", "") <> docIds) Then
        If CommitSiteWrites("{""update"":{""name"":""" & DocPath("_index") & """,""fields"":{" & _
            """docs"":{""arrayValue"":{""values"":[" & docIds & "]}}," & _
            """updatedAt"":{""timestampValue"":""" & UtcNowSite() & """}}}}") Then
            SaveSetting APP_KEY, SEC_KEY, "index", docIds
        End If
    End If

    ' 오늘 확인함 (오류가 있어도 자동은 하루 한 번만 - 고친 뒤엔 국소명_업로드 로 바로 올리기)
    SaveSetting APP_KEY, SEC_KEY, "lastDay", Format(Date, "yyyy-mm-dd")
Done:
    Application.AutomationSecurity = oldSec
    Application.DisplayAlerts = oldAlert
    Application.EnableEvents = oldEvt
    Application.ScreenUpdating = oldScr
    Application.StatusBar = False

    RunSiteSync = "업로드 " & nUp & "개 · 변경 없음 " & nSame & "개 · 오류 " & nErr & "개" & vbCrLf & vbCrLf & report
    Exit Function
Fail:
    report = report & "- 오류: " & Err.Description & vbCrLf
    nErr = nErr + 1
    On Error Resume Next
    For Each k In openBooks.Keys
        If openBooks(k)(1) Then openBooks(k)(0).Close SaveChanges:=False
    Next k
    Set openBooks = CreateObject("Scripting.Dictionary")
    On Error GoTo 0
    Resume Done
End Function

' 폴더에서 이름에 key 가 들어간 엑셀 파일 중 가장 최신 것 (앞 6자리 날짜 → 없으면 수정 날짜)
Private Function LatestFile(folder As String, key As String) As String
    Dim f As String, best As String, bestScore As Double, sc As Double
    folder = AddSlash(folder)
    On Error Resume Next
    f = Dir(folder & "*" & key & "*.xls*")
    Do While f <> ""
        If Left(f, 2) <> "~$" Then
            sc = 0
            If Len(f) >= 6 And IsNumeric(Left(f, 6)) Then sc = CDbl(Left(f, 6)) * 100000#
            sc = sc + CDbl(FileDateTime(folder & f))
            If sc > bestScore Then bestScore = sc: best = f
        End If
        f = Dir()
    Loop
    LatestFile = best
End Function

' 시트의 여러 열에서 국소명 읽기 (빈칸·중복 제외). 실패하면 Nothing, status 에 이유
'   exCols  : 이 열들 중 하나라도 글자/날짜가 있는 행은 건너뜀
'   txtCols : 이 열들 중 하나라도 txtWords(쉼표로 여러 개) 중 하나가 들어 있으면 건너뜀
'   nSkip   : 건너뛴 행 수 (국소명이 있는 행만 셈)
'   ※ 열마다 한 번에 배열로 읽어서 비교 → 행이 몇천 개여도 1초 안쪽
Private Function ReadNames(openBooks As Object, path As String, sh As String, cols As String, startRow As Long, _
        exCols As String, txtCols As String, txtWords As String, ByRef nSkip As Long, ByRef status As String) As Object
    Dim wb As Workbook, wsS As Worksheet, d As Object, c As Variant, lastR As Long, i As Long, j As Long
    Dim opened As Boolean, nm As String

    nm = Mid(path, InStrRev(path, "\") + 1)
    If openBooks.Exists(path) Then
        Set wb = openBooks(path)(0)
    Else
        On Error Resume Next
        Set wb = Workbooks(nm)                 ' 이미 열려 있으면 그대로 사용
        On Error GoTo 0
        If wb Is Nothing Then
            On Error Resume Next
            Application.AutomationSecurity = 3  ' msoAutomationSecurityForceDisable : 공정파일 매크로 안 돌림
            Set wb = Workbooks.Open(fileName:=path, UpdateLinks:=0, ReadOnly:=True, AddToMru:=False)
            On Error GoTo 0
            If wb Is Nothing Then
                status = "파일 열기 실패 (" & nm & ")"
                Exit Function
            End If
            opened = True
            wb.Windows(1).Visible = False
        End If
        openBooks.Add path, Array(wb, opened)
    End If

    On Error Resume Next
    Set wsS = wb.Worksheets(sh)
    On Error GoTo 0
    If wsS Is Nothing Then
        status = "시트 없음 (" & sh & ")"
        Exit Function
    End If

    Set d = CreateObject("Scripting.Dictionary")

    ' 국소명 열들의 마지막 행 (가장 아래까지)
    lastR = 0
    For Each c In Split(cols, ",")
        If c <> "" Then
            j = wsS.Cells(wsS.Rows.Count, CStr(c)).End(xlUp).Row
            If j > lastR Then lastR = j
        End If
    Next c
    If lastR < startRow Then
        Set ReadNames = d
        Exit Function
    End If

    Dim nameArr As Collection, exArr As Collection, txtArr As Collection, words As Variant
    Set nameArr = ColArrays(wsS, cols, startRow, lastR)
    Set exArr = ColArrays(wsS, exCols, startRow, lastR)
    Set txtArr = ColArrays(wsS, txtCols, startRow, lastR)
    If Trim(txtWords) <> "" Then words = Split(txtWords, ",") Else words = Array()

    Dim skipRow As Boolean, a As Variant, w As Variant, hasName As Boolean, cv As Variant
    For i = 1 To lastR - startRow + 1
        skipRow = False
        ' H: 내용(글자·날짜)이 있으면 끝난 국소
        For Each a In exArr
            cv = a(i, 1)
            If IsError(cv) Then
                skipRow = True
            ElseIf Not IsEmpty(cv) Then
                If Trim(CStr(cv)) <> "" Then skipRow = True
            End If
            If skipRow Then Exit For
        Next a
        ' I/J: 그 열에 문구가 들어 있으면 끝난 국소
        If Not skipRow And UBound(words) >= 0 Then
            For Each a In txtArr
                cv = a(i, 1)
                If Not IsError(cv) And Not IsEmpty(cv) Then
                    For Each w In words
                        If Trim(CStr(w)) <> "" Then
                            If InStr(1, CStr(cv), Trim(CStr(w)), vbTextCompare) > 0 Then skipRow = True: Exit For
                        End If
                    Next w
                End If
                If skipRow Then Exit For
            Next a
        End If

        If skipRow Then
            hasName = False
            For Each a In nameArr
                cv = a(i, 1)
                If Not IsError(cv) And Not IsEmpty(cv) Then
                    If Trim(CStr(cv)) <> "" Then hasName = True
                End If
            Next a
            If hasName Then nSkip = nSkip + 1
        Else
            For Each a In nameArr
                AddName d, a(i, 1)
            Next a
        End If
    Next i
    Set ReadNames = d
End Function

' 열 목록(AG,AH)의 r1~r2 행을 열마다 2차원 배열(1~n, 1)로 → Collection
Private Function ColArrays(wsS As Worksheet, cols As String, r1 As Long, r2 As Long) As Collection
    Dim out As New Collection, c As Variant, v As Variant, one(1 To 1, 1 To 1) As Variant
    For Each c In Split(cols, ",")
        If c <> "" Then
            v = wsS.Range(CStr(c) & r1 & ":" & CStr(c) & r2).Value
            If r1 = r2 Then
                one(1, 1) = v
                out.Add one
            Else
                out.Add v
            End If
        End If
    Next c
    Set ColArrays = out
End Function

Private Sub AddName(d As Object, x As Variant)
    Dim v As String
    If IsError(x) Or IsEmpty(x) Then Exit Sub
    v = CleanText(x)
    If v <> "" Then
        If Not d.Exists(v) Then d.Add v, True
    End If
End Sub

' 목록이 달라졌는지 비교용 (개수 + 글자 합 해시)
Private Function ListSig(d As Object) As String
    Dim k As Variant, s As String, h As Double, i As Long
    For Each k In d.Keys
        s = CStr(k)
        For i = 1 To Len(s)
            h = h * 31 + AscW(Mid(s, i, 1))
            h = h - Int(h / 2147483647#) * 2147483647#
        Next i
        h = h * 31 + 10
        h = h - Int(h / 2147483647#) * 2147483647#
    Next k
    ListSig = d.Count & "|" & Format(h, "0")
End Function

Private Function UploadNames(docId As String, grp As String, sh As String, cols As String, fileName As String, d As Object) As Boolean
    Dim k As Variant, vals As String
    For Each k In d.Keys
        If vals <> "" Then vals = vals & ","
        vals = vals & "{""stringValue"":""" & CStr(k) & """}"
    Next k
    UploadNames = CommitSiteWrites("{""update"":{""name"":""" & DocPath(docId) & """,""fields"":{" & _
        """names"":{""arrayValue"":{""values"":[" & vals & "]}}," & _
        """group"":{""stringValue"":""" & CleanText(grp) & """}," & _
        """sheet"":{""stringValue"":""" & CleanText(sh) & """}," & _
        """cols"":{""stringValue"":""" & CleanText(cols) & """}," & _
        """file"":{""stringValue"":""" & CleanText(fileName) & """}," & _
        """count"":{""integerValue"":""" & d.Count & """}," & _
        """updatedAt"":{""timestampValue"":""" & UtcNowSite() & """}}}}")
End Function

Private Function CommitSiteWrites(writes As String) As Boolean
    Dim http As Object, url As String
    url = "https://firestore.googleapis.com/v1/projects/" & PROJECT_ID & "/databases/(default)/documents:commit"
    On Error Resume Next
    Set http = CreateObject("MSXML2.ServerXMLHTTP.6.0")
    http.Open "POST", url, False
    http.setRequestHeader "Content-Type", "application/json; charset=utf-8"
    SetAuthHeader http
    http.send "{""writes"":[" & writes & "]}"
    CommitSiteWrites = (Err.Number = 0 And http.Status = 200)
    On Error GoTo 0
End Function

Private Function DocPath(docId As String) As String
    DocPath = "projects/" & PROJECT_ID & "/databases/(default)/documents/SiteNames/" & docId
End Function

Private Function SafeId(s As String) As String
    s = Replace(s, "/", "_")
    s = Replace(s, "\", "_")
    s = Replace(s, """", "")
    s = Replace(s, ".", "_")
    SafeId = s
End Function

Private Function AddSlash(p As String) As String
    If Right(p, 1) = "\" Then AddSlash = p Else AddSlash = p & "\"
End Function

Private Function UtcNowSite() As String
    UtcNowSite = Format(Now - TimeSerial(9, 0, 0), "yyyy-mm-dd\Thh:nn:ss") & "Z"
End Function
