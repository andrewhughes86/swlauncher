/* Lists the network adapters in use the way SOLIDWORKS does. It reads a value of each one, and starts
 * over with the same adapter if the value is empty, so one empty value keeps it busy forever.
 * Prints "adapters=N empty=M": M is the number of adapters it would never get past. */
#define COBJMACROS
#include <windows.h>
#include <wbemcli.h>
#include <stdio.h>

int main( void )
{
    IWbemLocator *locator;
    IWbemServices *services;
    IEnumWbemClassObject *list;
    IWbemClassObject *item;
    BSTR root = SysAllocString( L"ROOT\\CIMV2" ), language = SysAllocString( L"WQL" );
    BSTR query = SysAllocString( L"SELECT * FROM Win32_NetworkAdapterConfiguration WHERE IPEnabled=TRUE" );
    int adapters = 0, empty = 0;
    ULONG got;

    CoInitializeEx( NULL, COINIT_MULTITHREADED );
    CoInitializeSecurity( NULL, -1, NULL, NULL, RPC_C_AUTHN_LEVEL_DEFAULT, RPC_C_IMP_LEVEL_IMPERSONATE, NULL, 0, NULL );
    if (CoCreateInstance( &CLSID_WbemLocator, NULL, CLSCTX_INPROC_SERVER, &IID_IWbemLocator, (void **)&locator )) return 1;
    if (IWbemLocator_ConnectServer( locator, root, NULL, NULL, NULL, 0, NULL, NULL, &services )) return 2;
    if (IWbemServices_ExecQuery( services, language, query, WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY, NULL, &list )) return 3;
    while (IEnumWbemClassObject_Next( list, WBEM_INFINITE, 1, &item, &got ) == S_OK)
    {
        VARIANT address, hardware, name;
        VariantInit( &address );
        VariantInit( &hardware );
        VariantInit( &name );
        IWbemClassObject_Get( item, L"IPAddress", 0, &address, NULL, NULL );
        IWbemClassObject_Get( item, L"MACAddress", 0, &hardware, NULL, NULL );
        IWbemClassObject_Get( item, L"Description", 0, &name, NULL, NULL );
        fprintf( stderr, "%ls: address %s, hardware address %s\n", V_VT( &name ) == VT_BSTR ? V_BSTR( &name ) : L"?",
                 V_VT( &address ) == VT_NULL ? "empty" : "set", V_VT( &hardware ) == VT_NULL ? "empty" : "set" );
        adapters++;
        if (V_VT( &address ) == VT_NULL || V_VT( &hardware ) == VT_NULL) empty++;
        IWbemClassObject_Release( item );
    }
    printf( "adapters=%d empty=%d\n", adapters, empty );
    return 0;
}
