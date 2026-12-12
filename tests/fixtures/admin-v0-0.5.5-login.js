async function login(){
  const button=el("loginButton");
  if(Date.now()<loginCooldownUntilMs){
    const left=Math.ceil((loginCooldownUntilMs-Date.now())/1000);
    setMessage("loginMessage","Login masih ditahan sementara. Coba lagi dalam "+formatRetryWait(left)+".",true);
    return;
  }
  button.disabled=true;setMessage("loginMessage","Tahap 1/2 • Memverifikasi akun Owner di database StarDesk…");
  try{
    const username=val(el("username").value).trim(),password=val(el("password").value);
    if(!username||!password)throw new Error("Username dan password wajib diisi.");
    const result=await callApi("__admin_login",{email:username,password:password},"",52000);
    if(!result||!result.access_token||!result.refresh_token)throw new Error("ADMIN_LOGIN_RESPONSE_INVALID");
    accessToken=result.access_token;refreshToken=result.refresh_token;saveRefreshToken();
    setMessage("loginMessage","Tahap 2/2 • Memeriksa hak akses Owner dan organisasi StarDesk…");
    await finishLogin(result.user);
  }catch(error){
    accessToken="";refreshToken="";
    const status=Number(error&&error.httpStatus)||0;
    const code=String(error&&error.code||"");
    if(status===429||code==="LOGIN_RATE_LIMITED"||/RATE_LIMITED/.test(code)){
      const knownLoginLimit=code==="LOGIN_RATE_LIMITED";
      const seconds=Math.max(1,Math.min(900,Number(error.retryAfterSeconds)||(knownLoginLimit?60:60)));
      const reason=knownLoginLimit
        ?"Percobaan login Owner mencapai batas keamanan. Akun tidak dihapus dan proteksi tetap aktif."
        :"Gateway/Cloudflare membatasi permintaan Admin sementara (HTTP 429). Ini bukan bukti password salah.";
      startLoginCooldown(seconds,reason);
    }else setMessage("loginMessage",error.message||error,true);
  }
  finally{
    if(Date.now()>=loginCooldownUntilMs){button.disabled=false;button.textContent="Masuk ke Admin v0";}
  }
}
