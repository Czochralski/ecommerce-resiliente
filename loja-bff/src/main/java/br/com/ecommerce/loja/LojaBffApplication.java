package br.com.ecommerce.loja;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;

@SpringBootApplication
@ConfigurationPropertiesScan
public class LojaBffApplication {

    public static void main(String[] args) {
        SpringApplication.run(LojaBffApplication.class, args);
    }
}
