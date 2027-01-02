// InstaladorTARemoto.cs - Instalador grafico AUTOCONTENIDO de
// TechAlliance Remoto (TARemoto) para instalacion MANUAL (doble clic).
//
// Definicion de Ema (28/12/2026): "para mi el exe es para ejecutar y
// que automaticamente haga todo - no un ejecutable que descomprime
// una carpeta para que yo despues ejecute el script adentro. Si
// desarrollan un exe, que sea como los instaladores de cualquier
// aplicacion de Windows: se ejecuta, instala sin problema y sin
// romper nada."
//
// Que hace este exe (un solo archivo, sin pasos manuales):
//   1. Pide elevacion solo (app.manifest: requireAdministrator -> UAC
//      al doble clic, como cualquier instalador de Windows).
//   2. Trae EMBEBIDOS como recursos: TARemoto.exe + sciter.dll de la
//      arquitectura que corresponde y el motor de instalacion
//      Instalar-TARemoto.ps1 (EL MISMO script probado que usa la
//      flota; no se reescribio su logica). Los extrae a
//      %ProgramData%\TechAlliance\TARemoto-Setup y corre el script
//      como proceso hijo oculto.
//   3. Muestra una ventana con el avance por FASES (deteccion ->
//      copia -> servicio -> verificacion del ID), inferidas de hitos
//      REALES observables (el exe instalado en Program Files aparece/
//      se actualiza, el servicio TARemoto pasa a Running, el proceso
//      hijo termina y deja Resultado-TARemoto.json). Sin porcentajes
//      inventados: la barra avanza por fases cumplidas.
//   4. Al terminar: INSTALADO con la accion realizada (reemplazo /
//      paralelo / instalacion nueva) y el ID del clon, o el ERROR en
//      un area de texto de solo lectura SELECCIONABLE y COPIABLE
//      (Ctrl+C), con el mensaje del instalador, el codigo de salida y
//      la ruta del JSON, para pegarlo en un chat y depurarlo.
//   La ventana queda abierta hasta que el usuario la cierra.
//
// Modo laboratorio: con el argumento /prueba corre el MISMO flujo sin
// GUI (pensado para el runner de CI, sin escritorio interactivo) y
// deja el resultado en instalador-resultado.log junto a este exe;
// codigo de salida 0 = exito, 1 = error. Ver
// .github/workflows/taremoto-instalador-lab.yml.
//
// Destino: .NET Framework 4.6.2 (de fabrica en Server 2016, Win10 y
// Win11), WinForms por codigo, sin dependencias nuevas. La via del
// Agente de Soporte NO usa este exe: sigue con el script sellado de
// la Cola, silencioso, como siempre.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.ServiceProcess;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

[assembly: AssemblyTitle("Instalador de TechAlliance Remoto")]
[assembly: AssemblyDescription("Instalador manual autocontenido de TechAlliance Remoto (TARemoto)")]
[assembly: AssemblyCompany("TechAlliance")]
[assembly: AssemblyProduct("TechAlliance Remoto")]
[assembly: AssemblyVersion("1.5.5.0")]
[assembly: AssemblyFileVersion("1.5.5.0")]

namespace InstaladorTARemoto
{
    internal sealed class Resultado
    {
        public bool Exito;
        public bool JsonAusente;
        public string Accion = "";
        public string IdClon = "";
        public string IdVainilla = "";
        public string ServicioClon = "";
        public string Equipo = "";
        public string Error = "";
        public string CodigoSalida = "";
        public string RutaJson = "";
    }

    // Motor: extrae el payload embebido, corre el script motor como
    // proceso hijo y observa los hitos. Lo comparten la GUI y /prueba.
    internal sealed class MotorInstalacion
    {
        // T8 (remediacion F3 de la auditoria de seguridad 20270102):
        // SHA-256 esperados del payload embebido, verificados en
        // runtime DESPUES de extraer y ANTES de ejecutar nada elevado.
        // Estos valores son los del payload x64 rev. 6 + el motor T7;
        // los scripts de build (build-instalador.sh y el paso de
        // compilacion del laboratorio de CI) los REEMPLAZAN en su
        // copia de compilacion con los hashes del payload concreto
        // que embeben (x86 o banco), asi el valor compilado siempre
        // corresponde byte a byte a los recursos de ese exe.
        private const string HashExeEsperado = "7be739bf2a44d8227c2506a0bf82799e58a063ab48a308b295a905e43f612074";
        private const string HashDllEsperado = "4d97528e157c55ef1fabe9e37a9697116ab66660d7da6163f90a3a7abf80dd56";
        private const string HashScriptEsperado = "70523be5deefb5ebf496abcce54f2a42f812f8d2bfe9c0dd39475059d7530fa7";

        public readonly string DirSetup;
        public readonly string RutaJson;
        public readonly string RutaExeInstalado;
        public DateTime Inicio;
        public bool CopiaOk;
        public bool ServicioOk;
        private Process proc;

        public MotorInstalacion()
        {
            DirSetup = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                "TechAlliance", "TARemoto-Setup");
            RutaJson = Path.Combine(DirSetup, "Resultado-TARemoto.json");
            // Misma ruta que ve el script hijo ($env:ProgramFiles):
            // ambos procesos comparten bitness (el powershell hijo se
            // lanza desde este proceso), asi que el hito es coherente
            // en x64, en x86 sobre Windows 32 bits y en x86 sobre x64.
            RutaExeInstalado = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                "TARemoto", "TARemoto.exe");
        }

        public void PrepararYArrancar()
        {
            PrepararCarpetaSegura();
            Extraer("payload.TARemoto.exe", "TARemoto.exe");
            Extraer("payload.sciter.dll", "sciter.dll");
            Extraer("payload.Instalar-TARemoto.ps1", "Instalar-TARemoto.ps1");
            VerificarPayload();
            try { File.Delete(RutaJson); } catch { }
            Inicio = DateTime.Now;
            var psi = new ProcessStartInfo();
            psi.FileName = "powershell.exe";
            psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" +
                Path.Combine(DirSetup, "Instalar-TARemoto.ps1") + "\"";
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WindowStyle = ProcessWindowStyle.Hidden;
            proc = Process.Start(psi);
            if (proc == null)
                throw new InvalidOperationException("No se pudo lanzar PowerShell para correr el motor de instalacion.");
        }

        // T8/F3: la carpeta de extraccion vive en %ProgramData% (un
        // usuario estandar puede PRE-CREARLA en equipos multiusuario
        // o RDS y plantar contenido). Antes de extraer: si la ruta ya
        // existe como enlace (reparse point), se elimina y se recrea;
        // se fija una ACL SIN herencia con control total SOLO para
        // SYSTEM y Administradores, y se RELEE la ACL para comprobar
        // que ningun SID no privilegiado (Everyone, Usuarios,
        // Usuarios autenticados, CREATOR OWNER) tenga permisos de
        // escritura. Si algo de eso falla, se aborta sin ejecutar nada.
        private void PrepararCarpetaSegura()
        {
            string padre = Path.GetDirectoryName(DirSetup);
            Directory.CreateDirectory(padre);
            if (Directory.Exists(DirSetup) &&
                (File.GetAttributes(DirSetup) & FileAttributes.ReparsePoint) != 0)
            {
                // Un junction/symlink plantado: se quita el enlace
                // (Delete no recursivo no sigue el destino) y se crea
                // una carpeta real en su lugar.
                Directory.Delete(DirSetup, false);
            }
            Directory.CreateDirectory(DirSetup);
            var sec = new DirectorySecurity();
            sec.SetAccessRuleProtection(true, false);
            var system = new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null);
            var admins = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
            sec.AddAccessRule(new FileSystemAccessRule(system, FileSystemRights.FullControl,
                InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                PropagationFlags.None, AccessControlType.Allow));
            sec.AddAccessRule(new FileSystemAccessRule(admins, FileSystemRights.FullControl,
                InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                PropagationFlags.None, AccessControlType.Allow));
            Directory.SetAccessControl(DirSetup, sec);
            // Relectura de comprobacion: ningun SID no privilegiado
            // con derechos de escritura/modificacion.
            var noPriv = new[]
            {
                new SecurityIdentifier(WellKnownSidType.WorldSid, null),
                new SecurityIdentifier(WellKnownSidType.BuiltinUsersSid, null),
                new SecurityIdentifier(WellKnownSidType.AuthenticatedUserSid, null),
                new SecurityIdentifier(WellKnownSidType.CreatorOwnerSid, null)
            };
            const FileSystemRights escritura = FileSystemRights.Write | FileSystemRights.Modify |
                FileSystemRights.FullControl | FileSystemRights.CreateFiles |
                FileSystemRights.CreateDirectories | FileSystemRights.Delete |
                FileSystemRights.DeleteSubdirectoriesAndFiles | FileSystemRights.ChangePermissions |
                FileSystemRights.TakeOwnership;
            var leida = Directory.GetAccessControl(DirSetup);
            foreach (FileSystemAccessRule regla in leida.GetAccessRules(true, true, typeof(SecurityIdentifier)))
            {
                if (regla.AccessControlType != AccessControlType.Allow) continue;
                var sid = (SecurityIdentifier)regla.IdentityReference;
                foreach (var np in noPriv)
                {
                    if (sid.Equals(np) && (regla.FileSystemRights & escritura) != 0)
                        throw new InvalidOperationException(
                            "La carpeta de instalacion " + DirSetup + " permite escribir a usuarios sin privilegios (" +
                            sid.Value + ") y no se pudo endurecer. Instalacion abortada por seguridad: no se ejecuto nada.");
                }
            }
        }

        // T8/F3: hash SHA-256 de cada archivo extraido contra el
        // valor esperado compilado. Cualquier diferencia aborta ANTES
        // de lanzar PowerShell (nada elevado se ejecuta).
        private void VerificarPayload()
        {
            VerificarUno("TARemoto.exe", HashExeEsperado);
            VerificarUno("sciter.dll", HashDllEsperado);
            VerificarUno("Instalar-TARemoto.ps1", HashScriptEsperado);
        }

        private void VerificarUno(string nombre, string esperado)
        {
            string ruta = Path.Combine(DirSetup, nombre);
            string obtenido;
            using (var sha = SHA256.Create())
            using (var fs = File.OpenRead(ruta))
            {
                byte[] h = sha.ComputeHash(fs);
                var sb = new System.Text.StringBuilder(h.Length * 2);
                foreach (byte b in h) sb.Append(b.ToString("x2"));
                obtenido = sb.ToString();
            }
            if (!string.Equals(obtenido, esperado, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException(
                    "ERROR DE INTEGRIDAD: el archivo extraido " + nombre + " no coincide con el payload firmado " +
                    "(SHA256 obtenido: " + obtenido + "; esperado: " + esperado + "). " +
                    "Instalacion abortada por seguridad: no se ejecuto nada.");
        }

        private void Extraer(string recurso, string nombre)
        {
            var asm = Assembly.GetExecutingAssembly();
            using (Stream s = asm.GetManifestResourceStream(recurso))
            {
                if (s == null)
                    throw new InvalidOperationException("Falta el recurso interno del instalador: " + recurso);
                string dest = Path.Combine(DirSetup, nombre);
                using (var fs = new FileStream(dest, FileMode.Create, FileAccess.Write))
                    s.CopyTo(fs);
            }
        }

        public bool HijoTermino
        {
            get { return proc != null && proc.HasExited; }
        }

        private int? CodigoHijo
        {
            get
            {
                if (proc != null && proc.HasExited)
                {
                    try { return proc.ExitCode; } catch { return null; }
                }
                return null;
            }
        }

        // Fase actual segun hitos (0=deteccion, 1=copia, 2=servicio,
        // 3=verificacion). Cada fase exige la anterior, como en el
        // script: primero detecta, despues copia, despues el servicio.
        public int SondearFase()
        {
            if (!CopiaOk)
            {
                try
                {
                    if (File.Exists(RutaExeInstalado) &&
                        File.GetLastWriteTime(RutaExeInstalado) >= Inicio.AddSeconds(-2))
                        CopiaOk = true;
                }
                catch { }
                return CopiaOk ? 2 : 0;
            }
            if (!ServicioOk)
            {
                try
                {
                    using (var sc = new ServiceController("TARemoto"))
                    {
                        if (sc.Status == ServiceControllerStatus.Running)
                            ServicioOk = true;
                    }
                }
                catch { }
                return ServicioOk ? 3 : 2;
            }
            return 3;
        }

        public Resultado LeerResultado()
        {
            var r = new Resultado();
            r.RutaJson = RutaJson;
            var c = CodigoHijo;
            r.CodigoSalida = c.HasValue ? c.Value.ToString() : "(desconocido)";
            Dictionary<string, object> d = null;
            try
            {
                if (File.Exists(RutaJson))
                    d = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(File.ReadAllText(RutaJson));
            }
            catch { d = null; }
            if (d == null)
            {
                r.JsonAusente = true;
                r.Exito = false;
                return r;
            }
            Func<string, string> get = delegate(string k)
            {
                object v;
                return d.TryGetValue(k, out v) && v != null ? v.ToString() : "";
            };
            r.Accion = get("accion");
            r.IdClon = get("idClon");
            r.IdVainilla = get("idVainilla");
            r.ServicioClon = get("servicioClon");
            r.Equipo = get("equipo");
            r.Error = get("error");
            r.Exito = string.IsNullOrEmpty(r.Error);
            return r;
        }

        // Textos del resultado: UN solo lugar para la GUI y el log.
        public static string TextoExito(Resultado r)
        {
            string accionTexto;
            switch (r.Accion)
            {
                case "reemplazo":
                    accionTexto = "Reemplazo: esta PC tenia el RustDesk instalado por TechAlliance; se desinstalo y quedo SOLO TechAlliance Remoto.";
                    break;
                case "paralelo":
                    accionTexto = "Paralelo: esta PC tiene un RustDesk de OTRO prestador; NO se toco y sigue funcionando. TechAlliance Remoto quedo instalado en paralelo, con su propio ID.";
                    break;
                case "instalacion-nueva":
                    accionTexto = "Instalacion nueva: no habia ningun RustDesk en esta PC.";
                    break;
                default:
                    accionTexto = "Accion realizada: " + r.Accion;
                    break;
            }
            string t = "INSTALADO - TechAlliance Remoto quedo instalado en este equipo.\r\n\r\n" +
                accionTexto + "\r\n\r\n" +
                "ID de TechAlliance Remoto de este equipo: " + r.IdClon + "\r\n" +
                "Servicio del clon: " + r.ServicioClon + "\r\n" +
                "Equipo: " + r.Equipo;
            if (r.Accion == "paralelo" && !string.IsNullOrEmpty(r.IdVainilla))
                t += "\r\nID del RustDesk del otro prestador (sigue activo): " + r.IdVainilla;
            t += "\r\n\r\nGuarde el ID: es el numero que TechAlliance usa para conectarse a este equipo.";
            return t;
        }

        public static string TextoError(Resultado r)
        {
            if (r.JsonAusente)
            {
                return "ERROR - La instalacion NO se completo.\r\n\r\n" +
                    "El instalador termino SIN dejar su archivo de resultado (Resultado-TARemoto.json no existe o esta danado), asi que NO se puede confirmar que la instalacion haya terminado bien.\r\n\r\n" +
                    "Codigo de salida del instalador: " + r.CodigoSalida + "\r\n" +
                    "Ruta esperada del resultado: " + r.RutaJson + "\r\n\r\n" +
                    "Reintente la instalacion. Si el problema sigue, copie este texto (Ctrl+C) y peguelo en el chat con TechAlliance.";
            }
            return "ERROR - La instalacion NO se completo.\r\n\r\n" +
                "Mensaje del instalador:\r\n" + r.Error + "\r\n\r\n" +
                "Codigo de salida del instalador: " + r.CodigoSalida + "\r\n" +
                "Resultado completo (JSON): " + r.RutaJson + "\r\n" +
                "Equipo: " + r.Equipo + "\r\n" +
                "Accion intentada: " + r.Accion + "\r\n\r\n" +
                "Copie este texto (Ctrl+C) y peguelo en el chat con TechAlliance para que lo revisen.";
        }
    }

    internal sealed class FormInstalador : Form
    {
        private static readonly string[] NombresFases =
        {
            "Deteccion del RustDesk presente",
            "Copia del clon (TARemoto)",
            "Instalacion del servicio",
            "Verificacion del ID"
        };

        private readonly MotorInstalacion motor = new MotorInstalacion();
        private readonly Label lblEstado;
        private readonly Label[] lblFases = new Label[4];
        private readonly ProgressBar barra;
        private readonly TextBox txtResultado;
        private readonly Button btnCerrar;
        private readonly System.Windows.Forms.Timer timer;
        private bool terminado;

        public FormInstalador()
        {
            Text = "TechAlliance Remoto - Instalador";
            Size = new Size(580, 560);
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            var lblTitulo = new Label();
            lblTitulo.Text = "TechAlliance Remoto (TARemoto)";
            lblTitulo.Font = new Font("Segoe UI", 13f, FontStyle.Bold);
            lblTitulo.Location = new Point(16, 12);
            lblTitulo.Size = new Size(540, 28);
            Controls.Add(lblTitulo);

            lblEstado = new Label();
            lblEstado.Text = "Instalando...";
            lblEstado.Font = new Font("Segoe UI", 11f, FontStyle.Bold);
            lblEstado.Location = new Point(16, 44);
            lblEstado.Size = new Size(540, 26);
            Controls.Add(lblEstado);

            for (int i = 0; i < 4; i++)
            {
                var lbl = new Label();
                lbl.Text = "[    ]  " + (i + 1) + ". " + NombresFases[i];
                lbl.Font = new Font("Segoe UI", 10f);
                lbl.ForeColor = Color.Gray;
                lbl.Location = new Point(20, 78 + i * 24);
                lbl.Size = new Size(520, 22);
                Controls.Add(lbl);
                lblFases[i] = lbl;
            }

            barra = new ProgressBar();
            barra.Minimum = 0;
            barra.Maximum = 4;
            barra.Value = 0;
            barra.Style = ProgressBarStyle.Blocks;
            barra.Location = new Point(16, 178);
            barra.Size = new Size(532, 22);
            Controls.Add(barra);

            txtResultado = new TextBox();
            txtResultado.Multiline = true;
            txtResultado.ReadOnly = true;
            txtResultado.ScrollBars = ScrollBars.Vertical;
            txtResultado.Font = new Font("Consolas", 9.5f);
            txtResultado.Location = new Point(16, 212);
            txtResultado.Size = new Size(532, 248);
            txtResultado.Text = "Instalando TechAlliance Remoto...\r\nNo cierre esta ventana.";
            Controls.Add(txtResultado);

            btnCerrar = new Button();
            btnCerrar.Text = "Cerrar";
            btnCerrar.Size = new Size(110, 30);
            btnCerrar.Location = new Point(438, 472);
            btnCerrar.Enabled = false;
            btnCerrar.Click += delegate { Close(); };
            Controls.Add(btnCerrar);

            timer = new System.Windows.Forms.Timer();
            timer.Interval = 500;
            timer.Tick += TimerTick;

            Shown += FormShown;
            FormClosing += FormClosingHandler;
        }

        private void FormShown(object sender, EventArgs e)
        {
            try
            {
                motor.PrepararYArrancar();
            }
            catch (Exception ex)
            {
                var r = new Resultado();
                r.Exito = false;
                r.JsonAusente = false;
                r.Error = "No se pudo arrancar el motor de instalacion. Detalle: " + ex.Message;
                r.CodigoSalida = "(sin ejecutar)";
                r.RutaJson = motor.RutaJson;
                Finalizar(r);
                return;
            }
            timer.Start();
        }

        private void TimerTick(object sender, EventArgs e)
        {
            if (terminado) return;
            int fase = motor.SondearFase();
            ActualizarFases(fase);
            if (motor.HijoTermino)
            {
                Thread.Sleep(300);
                Finalizar(motor.LeerResultado());
            }
        }

        private void ActualizarFases(int faseActual)
        {
            bool[] ok = { motor.CopiaOk, motor.CopiaOk, motor.ServicioOk, terminado };
            // La fase 1 (deteccion) se cumple cuando se observa la 2:
            // el script detecta ANTES de copiar.
            int completas = 0;
            for (int i = 0; i < 4; i++)
            {
                if (ok[i])
                {
                    lblFases[i].Text = "[OK]  " + (i + 1) + ". " + NombresFases[i];
                    lblFases[i].ForeColor = Color.Green;
                    lblFases[i].Font = new Font("Segoe UI", 10f);
                    completas++;
                }
                else if (i == faseActual && !terminado)
                {
                    lblFases[i].Text = "[>>]  " + (i + 1) + ". " + NombresFases[i];
                    lblFases[i].ForeColor = Color.Black;
                    lblFases[i].Font = new Font("Segoe UI", 10f, FontStyle.Bold);
                }
                else
                {
                    lblFases[i].Text = "[    ]  " + (i + 1) + ". " + NombresFases[i];
                    lblFases[i].ForeColor = Color.Gray;
                    lblFases[i].Font = new Font("Segoe UI", 10f);
                }
            }
            barra.Value = completas;
            if (!terminado)
                lblEstado.Text = "Instalando... paso " + (faseActual + 1) + " de 4: " + NombresFases[faseActual];
        }

        private void Finalizar(Resultado r)
        {
            terminado = true;
            timer.Stop();
            if (r.Exito)
            {
                motor.CopiaOk = true;
                motor.ServicioOk = true;
                lblEstado.Text = "INSTALADO";
                lblEstado.ForeColor = Color.Green;
                txtResultado.Text = MotorInstalacion.TextoExito(r);
            }
            else
            {
                lblEstado.Text = "ERROR en la instalacion";
                lblEstado.ForeColor = Color.Red;
                txtResultado.Text = MotorInstalacion.TextoError(r);
            }
            ActualizarFases(3);
            btnCerrar.Enabled = true;
            AcceptButton = btnCerrar;
        }

        private void FormClosingHandler(object sender, FormClosingEventArgs e)
        {
            if (!terminado)
            {
                e.Cancel = true;
                lblEstado.Text = "Espere a que termine la instalacion...";
            }
        }
    }

    internal static class Program
    {
        // Modo laboratorio (CI): mismo flujo, sin GUI, con log.
        private static int EjecutarSinGui()
        {
            var motor = new MotorInstalacion();
            Resultado r;
            try
            {
                motor.PrepararYArrancar();
                while (!motor.HijoTermino)
                {
                    motor.SondearFase();
                    Thread.Sleep(500);
                }
                Thread.Sleep(300);
                r = motor.LeerResultado();
            }
            catch (Exception ex)
            {
                r = new Resultado();
                r.Exito = false;
                r.Error = "Excepcion del instalador: " + ex.Message;
                r.CodigoSalida = "(sin ejecutar)";
                r.RutaJson = motor.RutaJson;
            }
            var lineas = new List<string>();
            lineas.Add("exito=" + (r.Exito ? "si" : "no"));
            lineas.Add("accion=" + r.Accion);
            lineas.Add("idClon=" + r.IdClon);
            lineas.Add("idVainilla=" + r.IdVainilla);
            lineas.Add("servicioClon=" + r.ServicioClon);
            lineas.Add("equipo=" + r.Equipo);
            lineas.Add("error=" + r.Error);
            lineas.Add("codigoSalida=" + r.CodigoSalida);
            lineas.Add("jsonAusente=" + (r.JsonAusente ? "si" : "no"));
            lineas.Add("rutaJson=" + r.RutaJson);
            string log = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "instalador-resultado.log");
            try { File.WriteAllLines(log, lineas.ToArray()); } catch { }
            return r.Exito ? 0 : 1;
        }

        [STAThread]
        private static void Main(string[] args)
        {
            bool prueba = args.Length > 0 &&
                (string.Equals(args[0], "/prueba", StringComparison.OrdinalIgnoreCase) ||
                 string.Equals(args[0], "--prueba", StringComparison.OrdinalIgnoreCase));
            if (prueba)
            {
                Environment.Exit(EjecutarSinGui());
                return;
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new FormInstalador());
        }
    }
}
