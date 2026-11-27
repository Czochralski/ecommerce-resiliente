package br.com.ecommerce.pagamento.chaos;

import lombok.extern.slf4j.Slf4j;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

@Slf4j
@RestControllerAdvice
public class ChaosExceptionHandler {

    @ExceptionHandler(ChaosException.class)
    public ProblemDetail tratar(ChaosException e) {
        log.warn("[chaos] {}", e.getMessage());
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.SERVICE_UNAVAILABLE, e.getMessage());
        problem.setTitle("Serviço temporariamente indisponível (falha simulada)");
        return problem;
    }
}
