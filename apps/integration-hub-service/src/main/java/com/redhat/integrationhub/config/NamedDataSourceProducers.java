package com.redhat.integrationhub.config;

import jakarta.enterprise.context.ApplicationScoped;
import jakarta.enterprise.inject.Produces;
import jakarta.inject.Inject;
import jakarta.inject.Named;
import javax.sql.DataSource;

import io.agroal.api.AgroalDataSource;

/**
 * Exposes named JDBC data sources for Camel SQL endpoints.
 *
 * <p>Camel resolves these beans by {@code #ocipiDataSource} and {@code #statusDataSource}.
 */
@ApplicationScoped
public class NamedDataSourceProducers {

    @Inject
    @io.quarkus.agroal.DataSource("ocipi")
    AgroalDataSource ocipiAgroalDataSource;

    @Inject
    @io.quarkus.agroal.DataSource("status")
    AgroalDataSource statusAgroalDataSource;

    @Produces
    @Named("ocipiDataSource")
    public DataSource ocipiDataSource() {
        return ocipiAgroalDataSource;
    }

    @Produces
    @Named("statusDataSource")
    public DataSource statusDataSource() {
        return statusAgroalDataSource;
    }
}
