// Test double loaded only in the isolated validation process. No network or broker access.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace Microsoft.Graph.PowerShell.Authentication {
    public class GraphSession {
        public static readonly GraphSession Instance = new GraphSession();
        public GraphSession Environment { get { return this; } }
        public string Name = "Global";
        public string AzureADEndpoint = "https://login.microsoftonline.com";
        public string GraphEndpoint = "https://graph.microsoft.com";
    }
}

namespace Microsoft.Identity.Client {
    public interface IAccount {
        string Username { get; }
        string Environment { get; }
        AccountId HomeAccountId { get; }
    }

    public class AccountId {
        public readonly string Identifier;
        public AccountId(string id, string oid, string tenant) {
            if (id != oid + "." + tenant) throw new Exception("inconsistent home identity");
            Identifier = id;
        }
    }

    public class BrokerOptions {
        public enum OperatingSystems { Windows = 1 }
        public BrokerOptions(OperatingSystems os) {
            if (os != OperatingSystems.Windows) throw new Exception("expected Windows");
        }
    }

    public class PublicClientApplicationBuilder {
        public const string Tenant = "bbbbbbbb-dddd-4444-aaaa-222222222222";
        public const string UserId = "aaaaaaaa-1111-4444-bbbb-222222222222";
        public const string Client = "14d82eec-204b-4c2f-b7e8-296a70dab67e";
        public static string Scenario;
        public static readonly List<string> Calls = new List<string>();
        public bool Broker;
        private bool parent, authority, cp1;

        public static PublicClientApplicationBuilder Create(string id) {
            Calls.Add("build");
            if (id != Client) throw new Exception("wrong client");
            return new PublicClientApplicationBuilder();
        }
        public PublicClientApplicationBuilder WithAuthority(string url, bool validate) {
            authority = url == "https://login.microsoftonline.com/" + Tenant && validate;
            return this;
        }
        public PublicClientApplicationBuilder WithClientCapabilities(IEnumerable<string> caps) {
            cp1 = caps.Single() == "CP1";
            return this;
        }
        public PublicClientApplicationBuilder WithParentActivityOrWindow(Func<IntPtr> handle) {
            parent = handle != null;
            return this;
        }
        public PublicClientApplicationBuilder WithParentActivityOrWindow(Func<object> handle) {
            throw new Exception("wrong window overload");
        }
        public PublicClientApplicationBuilder Build() {
            if (!Broker || !authority || !cp1 || !parent) throw new Exception("missing broker settings");
            return this;
        }
        public Request AcquireTokenSilent(IEnumerable<string> scopes, IAccount user) {
            if (scopes.Single() != "DeviceManagementServiceConfig.ReadWrite.All" ||
                user.Username != "test@example.invalid" || user.Environment != "login.microsoftonline.com" ||
                user.HomeAccountId.Identifier != UserId + "." + Tenant) throw new Exception("wrong request");
            return new Request { Account = user };
        }
        public Request AcquireTokenSilent(IEnumerable<string> scopes, string loginHint) {
            throw new Exception("expected an account, not a login hint");
        }
    }

    public class Request {
        public IAccount Account;
        private bool force;
        private class WrongAccount : IAccount {
            public string Username { get { return "test@example.invalid"; } }
            public string Environment { get { return "login.microsoftonline.com"; } }
            public AccountId HomeAccountId {
                get {
                    string tenant = PublicClientApplicationBuilder.Tenant;
                    return new AccountId(Guid.Empty + "." + tenant, Guid.Empty.ToString(), tenant);
                }
            }
        }
        public Request WithForceRefresh(bool flag) { force = flag; return this; }
        public Task<Result> ExecuteAsync(CancellationToken cancellation) {
            if (!cancellation.CanBeCanceled || !force) throw new Exception("expected bounded force refresh");
            PublicClientApplicationBuilder.Calls.Add("refresh");
            string test = PublicClientApplicationBuilder.Scenario;
            if (test == "ui-required") throw new Exception("AADSTS50076 do_not_expose");
            var result = new Result { Account = Account };
            if (test == "other-tenant") result.TenantId = Guid.Empty.ToString();
            if (test == "other-home") result.Account = new WrongAccount();
            if (test == "non-broker") result.AuthenticationResultMetadata.TokenSource = "IdentityProvider";
            return Task.FromResult(result);
        }
    }

    public class Result {
        public IAccount Account;
        public string TenantId = PublicClientApplicationBuilder.Tenant;
        public Metadata AuthenticationResultMetadata = new Metadata();
        public string AccessToken { get { throw new Exception("do_not_expose"); } }
        public override string ToString() { return "do_not_expose"; }
    }
    public class Metadata { public string TokenSource = "Broker"; }
}

namespace Microsoft.Identity.Client.Broker {
    public static class BrokerExtension {
        public static PublicClientApplicationBuilder WithBroker(PublicClientApplicationBuilder builder, BrokerOptions options) {
            builder.Broker = options != null;
            return builder;
        }
    }
}
