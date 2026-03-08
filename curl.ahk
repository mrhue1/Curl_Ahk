#Requires AutoHotkey v2.0
; Simple Curl class
; Download libcurl at https://curl.se/windows/ for HTTP/2, brotli, and ssl support

whr := Curl("https://curl.se/libcurl/c/CURLOPT_ERRORBUFFER.html")
msgbox whr.ResponseHeaders
msgbox whr.ResponseText

#DllLoad "libcurl.dll"
class Curl {
     static ErrBuf:=curl.init()
	UserAgent := "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.110 Safari/537.36"
	Headers := "Accept-Encoding: gzip, deflate, br`r`nAccept-Language: en-US,en;q=0.5`r`n"
	Accept := "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8"
	AutoSave:= 1,	Cookies:= "", Proxy := "", CharSet := "UTF-8"

	static init() {
		Curl.Dll("curl_global_init", "Int", 0x03, "CDecl")		; 0x03 - CURL_GLOBAL_ALL
		OnExit(cleanup)
		Curl.WriteCallBack := CallbackCreate(Write, "CDecl")		; Use class methods for callbacks (instance methods not recognisable by RegisterCallBack)
		Curl.HeaderCallBack := CallbackCreate(Header, "CDecl")
		return Buffer(256,0)

		cleanup(*) => DllCall("libcurl\curl_global_cleanup", "CDecl")

		Write(data, size, nmemb, userdata) {
			this := ObjFromPtrAddRef(userdata)
			if !total_out := this.ResponseSize	{ ; first call, check if need to save to a file
				ResponseHeaders := this.ResponseHeaders
				if (!fn := this.Save) && (this.Autosave)	; If no Save file specified and AutoSave is on, check content disposition
				&& RegExMatch(ResponseHeaders,'i)Content-Disposition:.*filename=("\K[^"]+|' "'\K[^']+|\K.+)", &fn)
					fn := fn[]
				if (this.fn := fn) {	; Save user.File (signal that a file is being written) and open file for writing
					if !this.FileObj := FileOpen(fn ".partial", "a")	; Append destination file
						throw("CreateFile failed for " fn ".partial")
					if RegExMatch(ResponseHeaders, "i)Content-Range:\s*\K\d+", &pos) 
					&& !this.FileObj.Seek(pos[])		; If server returns content-range then move file pointer for resuming download
						throw("SetFilePointer for " fn ".partial failed")
				}
			} 
			if !this.fn {	; write to memory if file not specified
				if this.ResponseData is Buffer
					this.ResponseData.Size:=total_out+nmemb
				else this.ResponseData:=Buffer(total_out+nmemb)
				DllCall("RtlCopyMemory", "ptr", this.ResponseData.ptr+total_out, "ptr", data, "ptr", nmemb)
			} else this.FileObj.RawWrite(data, nmemb)
			this.ResponseSize:= total_out + nmemb	; save total bytes written
			return nmemb						; tell curl that all bytes were used
		}

		Header(data, size, nitems, userdata) {
			ObjFromPtrAddRef(userdata).ResponseHeaders .= StrGet(data,nitems,"UTF-8")
			return nitems
		}
	}

	__New(url:="",fn:="",head:="",data:="") {
		this.hEasy := DllCall("libcurl\curl_easy_init", "CDecl Ptr")
		DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10010,"Ptr",curl.ErrBuf,"CDecl Int")	; CURLOPT_ERRORBUFFER 
		DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",81,"UInt",1, "CDecl Int") 			; SSL_VERIFYHOST, True
		DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",64,"UInt",1, "CDecl Int") 			; SSL_VERIFYPEER, True
		DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10065,"AStr","curl-ca-bundle.crt", "CDecl Int")	; CAINFO, "curl-ca-bundle.crt"
		DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10001,"Ptr",obj := ObjPtrAddRef(this),"CDecl Int")	; CURLOPT_WRITEDATA
		DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10029,"Ptr",obj,"CDecl Int")	; CURLOPT_HEADERDATA
		DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",20011,"Ptr",Curl.WriteCallBack,"CDecl Int")	; CURLOPT_WRITEFUNCTION
		DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",20079,"Ptr",Curl.HeaderCallBack,"CDecl Int")	; CURLOPT_HEADERFUNCTION
		this.Open(url,fn,head)
		this.Send(data)
	}

	__Delete() {
		DllCall("libcurl\curl_easy_cleanup", "Ptr", this.hEasy, "CDecl")
		this.ClearResponse()
	}

	Open(url:="",fn:="",head:="") {
		if RegExMatch(url,"i)^(GET|POST|HEAD|OPTIONS|PUT|DELETE|CONNECT|TRACE|PATCH)$") {
		; Open(verb, url) syntax similar to WinHttpRequest 
			switch url {
				case "GET": DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",80,"UInt",1,"Cdecl Int")
				case "POST": DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",47,"UInt",1,"Cdecl Int")
				case "HEAD": DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",44,"UInt",1,"Cdecl Int")
				case "PUT":  DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",46,"UInt",1,"Cdecl Int")	; UPLOAD (PUT is deprecated)
				default: DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10036,"Astr",url,"Cdecl Int")
			}
			return this.SetUrl(fn)
		} else if url {
			this.SetUrl(url)
			this.SetRequestHeader(head)
			if FileExist(fn:=this.SetFile(fn)) {	; if file already exists then return file contents and skip download
				size:=FileGetSize(fn)
				if (size) && (this.AutoSave != -1) {
					this.ClearResponse()
					this.ResponseSize := size
					this.MapFile(fn)
					return this.ResponseText := StrGet(this.ResponseBody, "UTF-8")
				}
			}
		}
	}

	SetCredentials(UserName, Password:="", Proxy:=0, Method:="") {
		if Method {
			if !IsInteger(Method)
				Method := (-(Method="Any") & ~(1<<4))	; All except CURLAUTH_DIGEST_IE
				| (-(Method="AnySafe") & ~(1|(1<<4)))	; All except CURLAUTH_BASIC and CURLAUTH_DIGEST_IE
				| ((Method = "Basic")	      )
				| ((Method = "Digest")    << 1)
				| ((Method = "Negotiate") << 2)
				| ((Method = "GSSAPI")    << 2)
				| ((Method = "NTLM")      << 3)
				| ((Method = "DigestIE")  << 4)
				| ((Method = "NTLM_WB")   << 5)
				| ((Method = "Bearer")    << 6)
				| ((Method = "Only")      << 31)
		}
		if Proxy {
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10175,"AStr",UserName,"Cdecl Int")	; CURLOPT_PROXYUSERNAME 
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10176,"AStr",Password,"Cdecl Int")	; CURLOPT_PROXYPASSWORD
			if Method
				DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",111,"UInt",Method,"Cdecl Int")	; CURLOPT_PROXYAUTH 
		} else {
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10173,"AStr",UserName,"Cdecl Int")	; CURLOPT_USERNAME
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10174,"AStr",Password,"Cdecl Int")	; CURLOPT_PASSWORD  
			if Method
				DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",107,"UInt",Method,"Cdecl Int")	; CURLOPT_HTTPAUTH 
		}
	}

	SetFile(f:="",Autosave:="") {
		if (Autosave="")
			Autosave := this.Autosave
		if RegExMatch(f, "\\$") && !FileExist(f)			; Create Dir if non-existent Dir specified
			DirCreate(f)
		if (Autosave && !f) || InStr(FileExist(f),"D") {		; Generate filename if AutoSave or if Dir specified
			if RegExMatch(v_path := DecodeUri(this.urlpath), "[^/]+\.[^.]+$", &fn)
				fn := fn[]
			else if ((Autosave=-1) || (f))			; If can't get file.ext from Url and force download
				if RegExMatch(v_path, "[^/]+(?=/?$)") 	; append .html if has no extension or ends in /
					fn := ".html"
				else fn:="index.html"
			if f
				f := RTrim(f,"\") "\" StrReplace(fn, "?", "@")
			else	f := StrReplace(fn, "?", "@")
		}
		if (f) {	; Check for partial download and use Range Request to resume
			try
				this.Headers .= "Range: bytes=" FileGetSize(f ".partial") "-`r`n"	; Try force resume
			return this.Save := f	; Signal that file should be saved
		} 
	}

	SetRequestHeader(var,value:="") {
		if !value {
			Loop Parse var, "`n", "`r"
				if RegExMatch(A_LoopField, "\s*(.+)\s*[:= `t,]\s*(.+)\s*", &v)
					this.SetRequestHeader(v.1, v.2)
			return
		}
		this.Headers := var ": " trim(value, " ") "`r`n" this.Headers		; place newer headers at the front
	}

	SetUrl(url) {
		RegExMatch(url,"(?P<protocol>\w*://)?((?P<user>\w+):(?P<pwd>\w+)@)?(?P<host>[\w-.]*)(?P<port>:\d+)?(?P<path>.*)", &v)
		if v.host
			this.host := v.host
		else	v.host := this.host
		if v.user
			this.SetCredentials(v.user, v.pwd)
		this.url := v.protocol v.host v.port v.path
		this.urlpath := v.path
		Curl.Dll("curl_easy_setopt", "Ptr", this.hEasy, "Int", 10002, "AStr", this.url, "CDecl Int")
	}

	Send(data:="") {
		; Finalize headers
		Headers := "`r`n" this.Headers
		if this.host
			Headers .=  "Host: " this.Host "`r`n" 
		if this.Accept
			Headers .= "Accept: " this.Accept "`r`n"
		if this.UserAgent
			Headers .= "User-Agent: " this.UserAgent "`r`n"
		if this.Cookies
			Headers .= "Cookie: " this.Cookies "`r`n"

		; Finalize data
		if Data {
			if !InStr(Headers, "`nContent-Type: ")
				if RegexMatch(Data, "^\{")
					Headers .= "Content-Type: application/json`r`n"
				else if InStr(Data, "Content-Disposition") && RegexMatch(Data, "^[`r`n]*--\K.+", &boundary)
					Headers .= "Content-Type: multipart/form-data; boundary=" boundary[] "`r`n"
				else if InStr(Data, "<?xml") 
					Headers .= "Content-Type: text/xml`r`n"
				else Headers .= "Content-Type: application/x-www-form-urlencoded`r`n"
			PostData:= Buffer(PostSize := StrPut(Data, this.Charset))
			PostSize:= Strput(Data, PostData, PostSize, this.Charset)-1	; exclude terminating nul
			Headers .= "Content-Length: " PostSize "`r`n"
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",60, "UInt", PostSize,"Cdecl Int")	; POSTFIELDSIZE, dataSize
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10015,"Ptr", PostData,"Cdecl Int")	; COPYPOSTFIELDS, dataPtr
		} else PostSize := 0

		; https://curl.se/libcurl/c/curl_slist_append.html
		sList := 0	; Submit headers as a slist (use curl to create it because its internal structure changes)
		Headers := RegExReplace(Headers, "`aim)^([a-zA-Z]+)(-[a-zA-Z]+)?:", "$T1$T2:")	; Make Header title case
		done := ""
		Loop Parse Headers, "`n", "`r"	; Finalize headers, with headers at front overriding headers at the back
			if RegexMatch(A_LoopField, "[^:;]+[:;]", &Hd) && !RegExMatch(done, "`aim)^" Hd[]) {
				done .= A_LoopField "`r`n"
				if sTemp := DllCall("libcurl\curl_slist_append", "Ptr", sList, "AStr", A_LoopField, "CDecl Ptr")
					sList := sTemp			
				else {
					DllCall("libcurl\curl_slist_free_all", "Ptr", sList, "CDecl")
					throw("curl_slist_append failed")
				}
			}
		if sList
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10023,"Ptr",sList,"Cdecl Int")
		If RegExMatch(done,"`aim)Accept-Encoding:\s*\K.+", &encoding)
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10102,"Astr",encoding[], "Cdecl Int")

		; Finalise Proxy
		if Proxy := this.Proxy {
			BypassList := this.HasOwnPro("BypassList") ? this.BypassList : ""
			Tunnel := this.HasOwnPro("Tunnel") ? this.Tunnel : 1
			if RegExMatch(Proxy, "i)^(Auto|IE|0|PreConfig)$") {	; https://github.com/vszakats/hb/blob/main/contrib/hbwin/win_proxyc.c
				ProxyConfig:=Buffer(A_PtrSize*4, 0)		; WINHTTP_CURRENT_USER_IE_PROXY_CONFIG
				AutoProxyOption:=Buffer(8+A_PtrSize*2+8,0)	; WINHTTP_AUTOPROXY_OPTIONS 

				if !DllCall("WinHttp\WinHttpGetIEProxyConfigForCurrentUser", "Ptr", ProxyConfig)
					throw OsError()

				if AutoDetect := NumGet(ProxyConfig, "UInt") {
					AutoConfig := NumGet(ProxyConfig, A_PtrSize, "Ptr")
					, PAC := StrGet(AutoConfig, "UTF-16")
					, DllCall("GlobalFree", "Ptr", AutoConfig, "Ptr")
					, NumPut("UInt",2,AutoProxyOption)	; WINHTTP_AUTOPROXY_CONFIG_URL
					, NumPut("Ptr",StrPtr(PAC),AutoProxyOption,8)
				} else NumPut("UInt",1,"UInt",2, AutoProxyOption)	; WINHTTP_AUTOPROXY_AUTO_DETECT, WINHTTP_AUTO_DETECT_TYPE_DNS_A

				if ProxyServer := NumGet(ProxyConfig, A_PtrSize*2, "Ptr") 
					Proxy := StrGet(ProxyServer, "UTF-16")
					, DllCall("GlobalFree", "Ptr", ProxyServer, "Ptr")
				else Proxy := ""

				if ProxyBypass := NumGet(ProxyConfig, A_PtrSize*3, "Ptr")
					BypassList := StrGet(ProxyBypass, "UTF-16")
					, DllCall("GlobalFree", "Ptr", ProxyBypass, "Ptr")
			
				if AutoDetect {
					if !hInternet := DllCall("WinHttp\WinHttpOpen", "Ptr", 0, "uint", 4, "Ptr", 0, "Ptr", 0, "uint", 0, "ptr")
						throw OsError()

					NumPut("UInt",1,AutoProxyOption, 12 + A_PtrSize*2)
					ProxyInfo:=Buffer(4+A_PtrSize*2, 0)	; WINHTTP_PROXY_INFO

					if !DllCall("WinHttp\WinHttpGetProxyForUrl", "Ptr", hInternet, "Str", this.url, "Ptr", AutoProxyOption, "Ptr", ProxyInfo)
						throw OsError()
				
					if ProxyServer := NumGet(ProxyInfo, 4, "Ptr") 
						Proxy := StrGet(ProxyServer, "UTF-16")
						, DllCall("GlobalFree", "Ptr", ProxyServer, "Ptr")
					else Proxy := ""
		
					if ProxyBypass := NumGet(ProxyInfo, 4 + A_PtrSize, "Ptr")
						BypassList := StrGet(ProxyBypass, "UTF-16")
						, DllCall("GlobalFree", "Ptr", ProxyBypass, "Ptr")
				}
				msgbox AutoDetect "`nPAC: " PAC "`nProxy: " Proxy "`n" BypassList
			}
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10004,"astr",Proxy,"Cdecl Int")		; CURLOPT_PROXY
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",10177,"astr",BypassList,"Cdecl Int")	; CURLOPT_NOPROXY 
			DllCall("libcurl\curl_easy_setopt","Ptr",this.hEasy,"Int",61,"UInt",Tunnel,"Cdecl Int")		; CURLOPT_HTTPPROXYTUNNEL  
		}
		
		; Run Perform
		this.ClearResponse()				; clear previous reponse
		Curl.Dll("curl_easy_perform", "Ptr", this.hEasy, "CDecl")
		if sList
			DllCall("libcurl\curl_slist_free_all", "Ptr", sList, "CDecl")

		if (fn := this.fn)	{			; If download was saved to a file saved then close it and rename it
			this.FileObj.Close()
			SplitPath(fn, &FileName, &Dir, &Extension, &NameNoExt, &Drive)
			Dir .= Dir ? "\" NameNoExt : NameNoExt	; create prefix
			if Extension 				; create suffix
				Extension := "." Extension
			while FileExist(fn)			; find suitable filename
				fn := Dir "(" A_Index ")" Extension
			FileMove(Dir Extension ".partial", fn)
			this.MapFile(fn)			; rename and map file to memory to response body
		}  else this.ResponseBody := this.ResponseData

		if RegExMatch(this.ResponseHeaders,"`aim)Content-Type:.+charset=\K.+", &Charset)	; RegExMatch cannot set class instance variables
			this.Charset := Charset[]
		return this.ResponseText := StrGet(this.ResponseBody, this.Charset)
	}

	ClearResponse() {
		if this.HasOwnProp("hMapFile")
			DllCall("UnmapViewOfFile", "Ptr", this.ResponseBody)
			, DllCall("CloseHandle", "Ptr", this.hMapFile)
			, DllCall("CloseHandle", "Ptr", this.hFile)
		this.fn := this.hMapFile := this.FileObj := this.ResponseHeaders := this.ResponseBody := this.ResponseData := this.ResponseText := "", this.ResponseSize := 0
	}

	MapFile(fn) {
		this.hFile := DllCall("CreateFile", "Ptr", StrPtr(fn)
			, "UInt", 0x80000000	; GENERIC_WRITE := 0x40000000, GENERIC_READ := 0x80000000
			, "UInt", 0x00000004	; dwShareMode, FILE_SHARE_DELETE 0x00000004 to allow rename while file is open
			, "Ptr", 0		; lpSecurityAttributes
			, "UInt", 3		; dwCreationDisposition, CREATE_NEW 1, CREATE_ALWAYS 2, OPEN_EXISTING 3 
			, "UInt", 0		; dwFlagsAndAttributes
			, "Ptr", 0		; hTemplateFile
			, "Ptr")
		this.hMapFile := DllCall("CreateFileMapping", "Ptr", this.hFile
			, "Ptr",0		; lpFileMappingAttributes
			, "UInt",2		; PAGE_READWRITE := 0x4,   PAGE_READONLY := 0x2
			, "UInt",0		; dwMaximumSizeHigh, if zero then size of original file is used but original file size must not be zero
			, "UInt",0		; dwMaximumSizeLow, if original file size is zero, use non-zero value to expand created file to that value
			, "Ptr",0		; lpName
			, "Ptr")
		this.ResponseBody := DllCall("MapViewOfFile", "Ptr", this.hMapFile
			, "UInt", 4		; FILE_MAP_ALL_ACCESS := 0x0F001F,   FILE_MAP_READ := 0x4
			, "UInt",0		; dwFileOffsetHigh
			, "UInt",0		; dwFileOffsetLow
			, "Ptr",0, "Ptr")	; dwNumberOfBytesToMap
		this.fn := fn		; Set the name for the file currently loaded in memory
		this.Save := ""		; Clear Save to for next download
	}

	static Dll(f,args*) {
		if err:=DllCall("libcurl\" f, args*)
			throw Error(f " #" err " " DllCall("libcurl\curl_easy_strerror","Int",err,"CDecl AStr"),,StrGet(curl.ErrBuf,"cp0"))
	}
}

js(fn,arg) {
	static Doc:=ComObject("htmlfile")
		, JS:=(Doc.write('<meta http-equiv="X-UA-Compatible" content="IE=9">'), Doc.parentWindow)
	Return JS.%fn%(arg)
}

DecodeURI(text) => JS("decodeURI",text)

; encodeURIComponent() escapes all characters except:    A-Z a-z 0-9 - _ . ! ~ * ' ( )
; encodeURI() escapes all characters except:		 A-Z a-z 0-9 ; , / ? : @ & = + $ - _ . ! ~ * ' ( ) #
EncodeURI(text, component := "Component") => JS("encodeURI" Component, text)
