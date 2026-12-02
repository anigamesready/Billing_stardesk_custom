using System.Linq;
using System.Windows.Forms;

namespace AniGamesReady.Agent.Tray;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        var startHiddenToTray = args.Any(arg =>
            string.Equals(arg, "--startup-hidden", StringComparison.OrdinalIgnoreCase));
        Application.Run(new AgentTrayForm(startHiddenToTray));
    }
}
