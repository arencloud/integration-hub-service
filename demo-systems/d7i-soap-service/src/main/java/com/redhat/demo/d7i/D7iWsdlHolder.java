package com.redhat.demo.d7i;

/**
 * Static WSDL payload served by the D7I demo endpoint.
 */
public final class D7iWsdlHolder {

    private D7iWsdlHolder() {
    }

    public static final String WSDL = """
        <?xml version=\"1.0\" encoding=\"UTF-8\"?>
        <definitions xmlns=\"http://schemas.xmlsoap.org/wsdl/\"
                     xmlns:soap=\"http://schemas.xmlsoap.org/wsdl/soap/\"
                     xmlns:tns=\"http://example.d7i/\"
                     xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\"
                     targetNamespace=\"http://example.d7i/\"
                     name=\"D7IService\">
          <types>
            <xsd:schema targetNamespace=\"http://example.d7i/\">
              <xsd:element name=\"submitRequest\" type=\"xsd:string\"/>
              <xsd:element name=\"submitResponse\" type=\"xsd:string\"/>
            </xsd:schema>
          </types>
          <message name=\"SubmitRequest\"><part name=\"payload\" element=\"tns:submitRequest\"/></message>
          <message name=\"SubmitResponse\"><part name=\"payload\" element=\"tns:submitResponse\"/></message>
          <portType name=\"D7IPortType\">
            <operation name=\"submit\"><input message=\"tns:SubmitRequest\"/><output message=\"tns:SubmitResponse\"/></operation>
          </portType>
          <binding name=\"D7IBinding\" type=\"tns:D7IPortType\">
            <soap:binding style=\"document\" transport=\"http://schemas.xmlsoap.org/soap/http\"/>
            <operation name=\"submit\">
              <soap:operation soapAction=\"submit\"/>
              <input><soap:body use=\"literal\"/></input>
              <output><soap:body use=\"literal\"/></output>
            </operation>
          </binding>
          <service name=\"D7IService\">
            <port name=\"D7IPort\" binding=\"tns:D7IBinding\">
              <soap:address location=\"http://localhost:8082/soap/d7i\"/>
            </port>
          </service>
        </definitions>
        """;
}
