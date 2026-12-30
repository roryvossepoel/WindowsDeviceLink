using System;
using System.Runtime.InteropServices;
using Microsoft.Identity.Client;

namespace WindowsDeviceLink.Wam
{
    // One verified home account. Never pick an account from the broker cache.
    public sealed class LookupAccount : IAccount
    {
        public string Username { get; private set; }
        public string Environment { get { return "login.microsoftonline.com"; } }
        public AccountId HomeAccountId { get; private set; }

        public LookupAccount(string upn, string objectId, string tenantId)
        {
            Username = upn;
            HomeAccountId = new AccountId(objectId + "." + tenantId, objectId, tenantId);
        }

        // MSAL can invoke the parent callback on a thread without a PowerShell runspace.
        [DllImport("kernel32.dll")]
        private static extern IntPtr GetConsoleWindow();

        [DllImport("user32.dll")]
        private static extern IntPtr GetAncestor(IntPtr handle, uint flags);

        private static IntPtr GetParent()
        {
            IntPtr console = GetConsoleWindow();
            IntPtr owner = GetAncestor(console, 3); // GA_ROOTOWNER
            return owner == IntPtr.Zero ? console : owner;
        }

        public static Func<IntPtr> Parent() { return new Func<IntPtr>(GetParent); }
    }
}
